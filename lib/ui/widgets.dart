import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/labels.dart';
import 'account_widgets.dart';
import 'message_commands.dart';
import 'message_screen.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';
import 'swipe_area.dart';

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
    this.swipeable = true,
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

  /// 옆으로 밀어 정리할 수 있는 줄인지. 여러 통을 고르는 중에는 끈다.
  final bool swipeable;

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

    return SelectionTile(
      selected: selected || isOpen,
      indent: indent,
      swipe: swipeable ? SwipeActions.of(context, [message]) : null,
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
      onLongPress: onLongPress ?? () => showMessageSheet(context, message),
      onSecondaryTapDown: (details) =>
          showMessageMenu(context, details.globalPosition, message),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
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
    );
  }
}

/// 목록의 한 줄. 골라져 있으면 둥근 배경으로 구분한다.
class SelectionTile extends StatelessWidget {
  const SelectionTile({
    super.key,
    required this.selected,
    required this.child,
    this.indent = 0,
    this.swipe,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
  });

  final bool selected;
  final double indent;

  /// 옆으로 밀었을 때의 동작. null이면 밀리지 않는다.
  final SwipeActions? swipe;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTapDown;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tile = Material(
      color: selected
          ? Theme.of(context).colorScheme.secondaryContainer
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTapDown: onSecondaryTapDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: child,
        ),
      ),
    );
    return Semantics(
      selected: selected,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8 + indent, 2, 8, 2),
        child: switch (swipe) {
          final actions? => SwipeArea(actions: actions, child: tile),
          null => tile,
        },
      ),
    );
  }
}

/// 묶음과 그 안의 메일을 잇는 선. 발신자 아이콘 아래에서 내려와
/// 각 메일 앞으로 꺾인다.
class ThreadLine extends StatelessWidget {
  const ThreadLine.start({super.key, required this.child})
    : _isStart = true,
      isLast = false;

  const ThreadLine.item({super.key, required this.isLast, required this.child})
    : _isStart = false;

  /// 묶음 줄이면 true. 아이콘 아래부터 선을 시작한다.
  final bool _isStart;

  /// 묶음의 마지막 메일이면 선을 여기에서 끝낸다.
  final bool isLast;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _ThreadLinePainter(
      color: Theme.of(context).colorScheme.outline,
      isStart: _isStart,
      isLast: isLast,
    ),
    child: child,
  );
}

class _ThreadLinePainter extends CustomPainter {
  const _ThreadLinePainter({
    required this.color,
    required this.isStart,
    required this.isLast,
  });

  /// 발신자 아이콘(반지름 18)의 가운데 위치.
  static const _x = 34.0;
  static const _avatarRadius = 18.0;

  /// 들여 쓴 메일 줄의 첫 글줄 높이와, 줄 배경이 시작하는 위치.
  static const _itemY = 22.0;
  static const _itemX = 54.0;
  static const _corner = 8.0;

  final Color color;
  final bool isStart;
  final bool isLast;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    if (isStart) {
      canvas.drawLine(
        Offset(_x, size.height / 2 + _avatarRadius + 4),
        Offset(_x, size.height),
        paint,
      );
      return;
    }
    canvas.drawPath(
      Path()
        ..moveTo(_x, 0)
        ..lineTo(_x, _itemY - _corner)
        ..quadraticBezierTo(_x, _itemY, _x + _corner, _itemY)
        ..lineTo(_itemX, _itemY),
      paint,
    );
    if (!isLast) {
      canvas.drawLine(
        const Offset(_x, _itemY - _corner),
        Offset(_x, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ThreadLinePainter oldDelegate) =>
      color != oldDelegate.color ||
      isStart != oldDelegate.isStart ||
      isLast != oldDelegate.isLast;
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
          // 넓은 화면에서는 사이드바에 계정 목록이 있다.
          if (MessageOpenScope.maybeOf(context) == null) const AccountButton(),
        ],
      ),
    );
  }
}
