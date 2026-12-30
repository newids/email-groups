import 'package:material_ui/material_ui.dart';

import '../data/database.dart';

/// 화면 너비가 이 값 이상이면 3단 배치를 쓴다.
const wideLayoutBreakpoint = 900.0;

/// 넓은 화면에서 Scaffold 없이 한 구획 안에 화면을 넣을 때 쓰는 틀.
/// Scaffold를 겹치면 하단 안내가 구획마다 한 번씩 뜨기 때문에 쓰지 않는다.
class PaneFrame extends StatelessWidget {
  const PaneFrame({super.key, required this.appBar, required this.body});

  final PreferredSizeWidget appBar;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: appBar.preferredSize.height, child: appBar),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// 넓은 화면에서 메일을 새 화면으로 열지 않고 오른쪽 구획에 띄우도록 연결한다.
class MessageOpenScope extends InheritedWidget {
  const MessageOpenScope({
    super.key,
    required this.openId,
    required this.onOpen,
    required this.onRemoved,
    required super.child,
  });

  /// 지금 열려 있는 메일의 id.
  final String? openId;
  final ValueChanged<Message> onOpen;

  /// 보관하거나 삭제한 메일의 id를 알린다. 열려 있던 메일이면 닫는다.
  final ValueChanged<Set<String>> onRemoved;

  static MessageOpenScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MessageOpenScope>();

  @override
  bool updateShouldNotify(MessageOpenScope oldWidget) =>
      openId != oldWidget.openId;
}
