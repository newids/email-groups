import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/mail_message.dart';
import '../settings/preferences.dart';
import 'mail_actions.dart';
import 'pane_scope.dart';
import 'session_scope.dart';

/// 옆으로 밀어 실행할 동작. 휴대폰 너비의 화면에서만 쓴다.
class SwipeActions {
  const SwipeActions({
    this.right,
    this.left,
    this.count = 1,
    required this.run,
  });

  /// 오른쪽, 왼쪽으로 밀었을 때의 동작. null이면 그 방향으로는 움직이지 않는다.
  final MailAction? right;
  final MailAction? left;

  /// 동작이 적용되는 메일 수.
  final int count;

  /// 동작을 실행한다. 메일이 실제로 바뀌었으면 true를 돌려준다.
  final Future<bool> Function(MailAction action) run;

  /// [messages]에 쓸 동작을 설정에서 읽는다. 넓은 화면이거나 두 방향 모두
  /// 꺼져 있으면 null.
  static SwipeActions? of(BuildContext context, List<Message> messages) {
    if (MessageOpenScope.maybeOf(context) != null) return null;
    final preferences = SessionScope.of(context).preferences;
    MailAction? resolve(SwipeAction action) => switch (action) {
      SwipeAction.toggleRead =>
        messages.any((m) => m.isUnread)
            ? MailAction.markRead
            : MailAction.markUnread,
      SwipeAction.archive => MailAction.archive,
      SwipeAction.trash => MailAction.trash,
      SwipeAction.none => null,
    };
    final right = resolve(preferences.swipeRight);
    final left = resolve(preferences.swipeLeft);
    if (right == null && left == null) return null;
    return SwipeActions(
      right: right,
      left: left,
      count: messages.length,
      run: (action) => performMailAction(
        context,
        action,
        () async => messages,
        mergeUndo: true,
      ),
    );
  }
}

/// 안의 줄을 손가락으로 밀 수 있게 하고, 줄이 있던 자리에 실행할 동작을 보여준다.
///
/// 줄 너비의 [threshold]만큼 민 뒤 손을 떼야 실행한다. 빠르게 튕기는 것만으로는
/// 실행하지 않는다.
class SwipeArea extends StatefulWidget {
  const SwipeArea({super.key, required this.actions, required this.child});

  static const threshold = 0.35;

  final SwipeActions actions;
  final Widget child;

  @override
  State<SwipeArea> createState() => _SwipeAreaState();
}

class _SwipeAreaState extends State<SwipeArea>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this, value: 0);

  /// 밀기 시작할 때의 동작. 미는 도중 메일 상태가 바뀌어도 보여준 동작을 실행한다.
  SwipeActions? _dragging;
  bool _armed = false;
  bool _running = false;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  double get _width => context.size?.width ?? 1;

  void _start(DragStartDetails details) {
    if (_running) return;
    _offset.stop();
    _dragging = widget.actions;
    _armed = false;
  }

  void _update(DragUpdateDetails details) {
    final actions = _dragging;
    if (actions == null) return;
    _offset.value = (_offset.value + details.delta.dx).clamp(
      actions.left == null ? 0 : -_width,
      actions.right == null ? 0 : _width,
    );
    final armed = _offset.value.abs() >= _width * SwipeArea.threshold;
    if (armed != _armed) {
      setState(() => _armed = armed);
      if (armed) HapticFeedback.mediumImpact();
    }
  }

  Future<void> _end() async {
    final actions = _dragging;
    if (actions == null) return;
    _dragging = null;
    final action = _offset.value > 0 ? actions.right : actions.left;
    if (!_armed || action == null) {
      await _moveTo(0);
      return;
    }
    final removes = action == MailAction.archive || action == MailAction.trash;
    _running = true;
    if (removes) {
      // 묶음이 크면 확인 창이 뜨므로 줄을 화면 밖에 둔 채로 답을 기다린다.
      await _moveTo(_offset.value.sign * _width);
      if (!mounted) return;
      final done = await actions.run(action);
      if (!mounted) return;
      _running = false;
      if (!done) await _moveTo(0);
    } else {
      final done = actions.run(action);
      await _moveTo(0);
      await done;
      _running = false;
    }
  }

  void _cancel() {
    if (_dragging == null) return;
    _dragging = null;
    _moveTo(0);
  }

  Future<void> _moveTo(double target) async {
    final still = MediaQuery.disableAnimationsOf(context);
    try {
      await _offset
          .animateTo(
            target,
            duration: still ? Duration.zero : const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          )
          .orCancel;
    } on TickerCanceled {
      // 다시 밀기 시작했거나 줄이 사라진 경우다.
    }
    if (mounted && target == 0 && _armed) setState(() => _armed = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final insets = MediaQuery.systemGestureInsetsOf(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final actions = _dragging ?? widget.actions;
    return Semantics(
      customSemanticsActions: {
        for (final action in {?actions.right, ?actions.left})
          CustomSemanticsAction(label: actionLabel(action)): () =>
              widget.actions.run(action),
      },
      child: RawGestureDetector(
        gestures: {
          _RowDragRecognizer:
              GestureRecognizerFactoryWithHandlers<_RowDragRecognizer>(
                _RowDragRecognizer.new,
                (recognizer) => recognizer
                  ..minX = max(24, insets.left)
                  ..maxX = screenWidth - max(24, insets.right)
                  ..onStart = _start
                  ..onUpdate = _update
                  ..onEnd = ((_) => _end())
                  ..onCancel = _cancel,
              ),
        },
        child: AnimatedBuilder(
          animation: _offset,
          builder: (context, child) {
            final dx = _offset.value;
            final action = dx > 0
                ? actions.right
                : dx < 0
                ? actions.left
                : null;
            return ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                children: [
                  if (action != null)
                    Positioned.fill(
                      child: _Background(
                        action: action,
                        count: actions.count,
                        toRight: dx > 0,
                        armed: _armed,
                      ),
                    ),
                  Transform.translate(
                    offset: Offset(dx, 0),
                    child: ColoredBox(
                      color: action == null
                          ? Colors.transparent
                          : scheme.surface,
                      child: child,
                    ),
                  ),
                ],
              ),
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}

class _Background extends StatelessWidget {
  const _Background({
    required this.action,
    required this.count,
    required this.toRight,
    required this.armed,
  });

  final MailAction action;
  final int count;
  final bool toRight;

  /// 지금 손을 떼면 실행되는 거리까지 밀었는지.
  final bool armed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (idle, onIdle, active, onActive) = action == MailAction.trash
        ? (
            scheme.errorContainer,
            scheme.onErrorContainer,
            scheme.error,
            scheme.onError,
          )
        : (
            scheme.secondaryContainer,
            scheme.onSecondaryContainer,
            scheme.primary,
            scheme.onPrimary,
          );
    final color = armed ? onActive : onIdle;
    return ColoredBox(
      color: armed ? active : idle,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisAlignment: toRight
              ? MainAxisAlignment.start
              : MainAxisAlignment.end,
          children: [
            Icon(actionIcons[action], color: color, size: 20),
            const SizedBox(width: 8),
            Text(
              count > 1
                  ? '${actionLabel(action)} $count통'
                  : actionLabel(action),
              style: TextStyle(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// 손가락으로 가로로 미는 동작만 받는다. 화면 양쪽 끝은 운영체제의 뒤로 가기
/// 동작과 겹치므로 받지 않는다.
class _RowDragRecognizer extends HorizontalDragGestureRecognizer {
  _RowDragRecognizer()
    : super(
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
        },
      );

  double minX = 0;
  double maxX = double.infinity;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event.position.dx >= minX &&
      event.position.dx <= maxX &&
      super.isPointerAllowed(event);
}
