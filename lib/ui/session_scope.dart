import 'package:flutter/widgets.dart';

import '../auth/session_controller.dart';

/// 화면 트리 아래로 [SessionController]를 전달한다.
class SessionScope extends InheritedNotifier<SessionController> {
  const SessionScope({
    super.key,
    required SessionController controller,
    required super.child,
  }) : super(notifier: controller);

  static SessionController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionScope>()!.notifier!;
}
