import 'package:flutter/widgets.dart';

import '../data/mail_repository.dart';

/// 화면 트리 아래로 저장소와 현재 시각 함수를 전달한다.
class RepositoryScope extends InheritedWidget {
  const RepositoryScope({
    super.key,
    required this.repository,
    required this.now,
    required super.child,
  });

  final MailRepository repository;
  final DateTime Function() now;

  static RepositoryScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RepositoryScope>()!;

  @override
  bool updateShouldNotify(RepositoryScope oldWidget) =>
      repository != oldWidget.repository;
}
