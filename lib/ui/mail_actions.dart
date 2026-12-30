import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/mail_repository.dart';
import '../domain/mail_message.dart';
import 'ai_widgets.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';

/// 이 수 이상의 메일을 한 번에 바꿀 때는 먼저 확인을 받는다.
const confirmThreshold = 50;

const _actionLabels = {
  MailAction.markRead: '읽음으로 표시',
  MailAction.markUnread: '읽지 않음으로 표시',
  MailAction.archive: '보관',
  MailAction.trash: '삭제',
};

const actionIcons = {
  MailAction.markRead: Icons.mark_email_read_outlined,
  MailAction.markUnread: Icons.mark_email_unread_outlined,
  MailAction.archive: Icons.archive_outlined,
  MailAction.trash: Icons.delete_outline,
};

String actionLabel(MailAction action) => _actionLabels[action]!;

String _doneText(MailAction action, int count) => switch (action) {
  MailAction.markRead => '메일 $count통을 읽음으로 표시했습니다.',
  MailAction.markUnread => '메일 $count통을 읽지 않음으로 표시했습니다.',
  MailAction.archive => '메일 $count통을 보관했습니다.',
  MailAction.trash => '메일 $count통을 휴지통으로 옮겼습니다.',
};

String _confirmText(MailAction action, int count) => switch (action) {
  MailAction.markRead => '메일 $count통을 읽음으로 표시할까요?',
  MailAction.markUnread => '메일 $count통을 읽지 않음으로 표시할까요?',
  MailAction.archive => '메일 $count통을 보관할까요?',
  MailAction.trash => '메일 $count통을 휴지통으로 옮길까요?',
};

/// 안내 하나로 함께 되돌릴 수 있는 동작들.
class _UndoBatch {
  _UndoBatch(this.repository, this.action);

  final MailRepository repository;
  final MailAction action;
  final List<AppliedAction> applied = [];
  Object? notice;

  int get count => applied.fold(0, (sum, a) => sum + a.count);
}

/// 지금 안내가 떠 있는, 이어서 더할 수 있는 묶음.
_UndoBatch? _openBatch;

/// [load]가 돌려준 메일에 [action]을 실행하고, 실행 취소를 할 수 있는 안내를 띄운다.
/// 실제로 실행했으면 true를 돌려준다.
///
/// [mergeUndo]이면 앞선 안내가 떠 있는 동안 같은 동작을 이어서 했을 때 안내를
/// 합쳐, 실행 취소로 한꺼번에 되돌린다.
Future<bool> performMailAction(
  BuildContext context,
  MailAction action,
  Future<List<Message>> Function() load, {
  bool mergeUndo = false,
}) async {
  final repository = RepositoryScope.of(context).repository;
  final messenger = ScaffoldMessenger.of(context);
  // 넓은 화면에서는 안내가 화면 전체 너비를 차지하지 않게 한다.
  final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;

  final onRemoved = context
      .getInheritedWidgetOfExactType<MessageOpenScope>()
      ?.onRemoved;

  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> notify(
    String text, {
    SnackBarAction? snackBarAction,
  }) => showNotice(messenger, text, wide: wide, action: snackBarAction);

  final targets = await load();
  final count = switch (action) {
    MailAction.markRead => targets.where((m) => m.isUnread).length,
    MailAction.markUnread => targets.where((m) => !m.isUnread).length,
    MailAction.archive || MailAction.trash => targets.length,
  };
  if (count == 0) {
    notify(switch (action) {
      MailAction.markRead => '안 읽은 메일이 없습니다.',
      MailAction.markUnread => '읽은 메일이 없습니다.',
      MailAction.archive || MailAction.trash => '처리할 메일이 없습니다.',
    });
    return false;
  }

  if (count >= confirmThreshold) {
    if (!context.mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(_confirmText(action, count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(actionLabel(action)),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
  }

  try {
    final applied = await repository.applyAction(targets, action);
    if (applied == null) return false;
    if (action == MailAction.archive || action == MailAction.trash) {
      onRemoved?.call({for (final m in targets) m.id});
    }
    var batch = _openBatch;
    if (!mergeUndo ||
        batch == null ||
        batch.repository != repository ||
        batch.action != action) {
      batch = _UndoBatch(repository, action);
    }
    batch.applied.add(applied);
    final current = batch;
    _openBatch = mergeUndo ? current : null;
    final notice = notify(
      _doneText(action, current.count),
      snackBarAction: SnackBarAction(
        label: '실행 취소',
        onPressed: () async {
          try {
            if (_openBatch == current) _openBatch = null;
            for (final item in current.applied.reversed) {
              await repository.undoAction(item);
            }
          } catch (error) {
            notify('되돌리지 못했습니다.\n$error');
          }
        },
      ),
    );
    current.notice = notice;
    notice.closed.then((_) {
      if (_openBatch == current && current.notice == notice) _openBatch = null;
    });
    return true;
  } catch (error) {
    notify('${actionLabel(action)} 작업을 마치지 못했습니다.\n$error');
    return false;
  }
}

/// 메뉴에서 요약을 골랐다는 표시.
const _summarize = 'summarize';

Future<void> _runGroupChoice(
  BuildContext context,
  Object choice,
  String title,
  Future<List<Message>> Function() load,
) async {
  if (choice is MailAction) {
    await performMailAction(context, choice, load);
  } else {
    await showSummary(context, title: title, load: load);
  }
}

/// 묶음에 실행할 동작을 고르는 시트.
Future<void> showMailActionSheet(
  BuildContext context, {
  required String title,
  required int count,
  required int unread,
  required Future<List<Message>> Function() load,
}) async {
  final action = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (context) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitle(title),
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text('AI로 요약'),
              onTap: () => Navigator.of(context).pop(_summarize),
            ),
            ListTile(
              leading: Icon(actionIcons[MailAction.markRead]),
              title: Text(actionLabel(MailAction.markRead)),
              subtitle: Text(unread > 0 ? '안 읽은 메일 $unread통' : '안 읽은 메일 없음'),
              enabled: unread > 0,
              onTap: () => Navigator.of(context).pop(MailAction.markRead),
            ),
            ListTile(
              leading: Icon(actionIcons[MailAction.markUnread]),
              title: Text(actionLabel(MailAction.markUnread)),
              subtitle: Text(
                count > unread ? '읽은 메일 ${count - unread}통' : '읽은 메일 없음',
              ),
              enabled: count > unread,
              onTap: () => Navigator.of(context).pop(MailAction.markUnread),
            ),
            ListTile(
              leading: Icon(actionIcons[MailAction.archive]),
              title: const Text('보관'),
              subtitle: Text('메일 $count통을 받은편지함에서 뺍니다'),
              onTap: () => Navigator.of(context).pop(MailAction.archive),
            ),
            ListTile(
              leading: Icon(actionIcons[MailAction.trash]),
              title: const Text('삭제'),
              subtitle: Text('메일 $count통을 휴지통으로 옮깁니다'),
              onTap: () => Navigator.of(context).pop(MailAction.trash),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
  if (action == null || !context.mounted) return;
  await _runGroupChoice(context, action, title, load);
}

/// 화면 아래에 잠시 나타나는 안내를 띄운다.
/// 넓은 화면에서는 안내가 화면 전체 너비를 차지하지 않게 한다.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showNotice(
  ScaffoldMessengerState messenger,
  String text, {
  required bool wide,
  SnackBarAction? action,
}) {
  messenger.hideCurrentSnackBar();
  return messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      action: action,
      duration: const Duration(seconds: 6),
      // 실행 취소 버튼이 있어도 시간이 지나면 닫는다.
      persist: false,
      behavior: wide ? SnackBarBehavior.floating : null,
      width: wide ? 420 : null,
    ),
  );
}

RelativeRect menuPosition(BuildContext context, Offset position) {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final local = overlay.globalToLocal(position);
  return RelativeRect.fromLTRB(
    local.dx,
    local.dy,
    overlay.size.width - local.dx,
    overlay.size.height - local.dy,
  );
}

/// 마우스 오른쪽 버튼을 누른 자리에 묶음 전체에 실행할 동작 메뉴를 띄운다.
Future<void> showGroupMenu(
  BuildContext context,
  Offset position, {
  required String title,
  required int count,
  required int unread,
  required Future<List<Message>> Function() load,
}) async {
  final action = await showMenu<Object>(
    context: context,
    position: menuPosition(context, position),
    items: [
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text('메일 $count통', style: Theme.of(context).textTheme.bodySmall),
      ),
      const PopupMenuItem(
        value: _summarize,
        height: 40,
        child: MenuLabel(Icons.auto_awesome_outlined, 'AI로 요약'),
      ),
      for (final action in MailAction.values)
        PopupMenuItem(
          value: action,
          height: 40,
          enabled: switch (action) {
            MailAction.markRead => unread > 0,
            MailAction.markUnread => count > unread,
            MailAction.archive || MailAction.trash => true,
          },
          child: MenuLabel(actionIcons[action]!, actionLabel(action)),
        ),
    ],
  );
  if (action == null || !context.mounted) return;
  await _runGroupChoice(context, action, title, load);
}

/// 아이콘과 글자로 된 메뉴 항목의 내용.
class MenuLabel extends StatelessWidget {
  const MenuLabel(this.icon, this.text, {super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(text)],
  );
}

/// 아래에서 올라오는 메뉴의 제목.
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
}
