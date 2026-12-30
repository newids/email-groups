import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/auth_provider.dart';
import '../data/database.dart';
import '../data/mail_repository.dart';
import '../data/one_time_page.dart';
import '../domain/calendar_text.dart';
import '../domain/compose.dart';
import '../domain/labels.dart';
import '../domain/mail_message.dart';
import '../domain/message_export.dart';
import 'compose_screen.dart';
import 'mail_actions.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';
import 'session_scope.dart';

/// 메일 한 통에 실행할 수 있는 동작.
enum MessageCommand {
  reply('답장', Icons.reply),
  replyAll('전체 답장', Icons.reply_all),
  forward('전달', Icons.forward),
  toggleRead('읽음 처리', Icons.mark_email_read_outlined),
  archive('보관', Icons.archive_outlined),
  trash('삭제', Icons.delete_outline),
  print('출력', Icons.print_outlined),
  export('내보내기', Icons.save_alt),
  calendar('일정용으로 복사', Icons.event_outlined),
  copyAddress('발신자 주소 복사', Icons.content_copy),
  openWeb('Gmail에서 열기', Icons.open_in_new);

  const MessageCommand(this._label, this._icon);

  final String _label;
  final IconData _icon;

  MailAction? _action(Message message) => switch (this) {
    toggleRead =>
      message.isUnread ? MailAction.markRead : MailAction.markUnread,
    archive => MailAction.archive,
    trash => MailAction.trash,
    _ => null,
  };

  String labelFor(Message message) => switch (_action(message)) {
    final action? => actionLabel(action),
    null => _label,
  };

  IconData iconFor(Message message) => switch (_action(message)) {
    final action? => actionIcons[action]!,
    null => _icon,
  };

  /// 메뉴에서 이 동작 앞에 구분선을 넣을지.
  bool get startsSection =>
      this == toggleRead || this == print || this == calendar;
}

/// [message]에 쓸 수 있는 동작 목록.
List<MessageCommand> commandsFor(BuildContext context, Message message) {
  final source = RepositoryScope.of(context).repository.source;
  return [
    for (final command in MessageCommand.values)
      if (command != MessageCommand.openWeb ||
          source.webUri(message.threadId) != null)
        command,
  ];
}

/// 동작을 실행한다. 메일이 받은편지함에서 빠졌으면 true를 돌려준다.
///
/// [remoteImages]는 화면에서 원격 이미지를 보고 있는지로, 출력과 내보내기에도
/// 같은 설정을 쓴다.
Future<bool> runMessageCommand(
  BuildContext context,
  MessageCommand command,
  Message message, {
  bool remoteImages = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final repository = RepositoryScope.of(context).repository;
  final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
  void notify(String text) => showNotice(messenger, text, wide: wide);

  switch (command) {
    case MessageCommand.reply:
      await showCompose(context, message, ComposeKind.reply);
    case MessageCommand.replyAll:
      await showCompose(context, message, ComposeKind.replyAll);
    case MessageCommand.forward:
      await showCompose(context, message, ComposeKind.forward);
    case MessageCommand.toggleRead:
    case MessageCommand.archive:
    case MessageCommand.trash:
      final action = command._action(message)!;
      final done = await performMailAction(
        context,
        action,
        () async => [message],
      );
      return done && command != MessageCommand.toggleRead;
    case MessageCommand.print:
      try {
        final document = await _loadDocument(repository, message);
        final uri = await serveOnce(
          document.toHtml(
            remoteImages: remoteImages,
            printNonce: randomToken(),
          ),
        );
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          notify('인쇄할 브라우저를 열지 못했습니다.');
        }
      } catch (error) {
        notify('출력하지 못했습니다.\n$error');
      }
    case MessageCommand.export:
      final format = await showDialog<ExportFormat>(
        context: context,
        builder: (context) => const _FormatDialog(),
      );
      if (format == null || !context.mounted) return false;
      // iPad에서는 공유 창을 띄울 위치가 필요하다.
      final size = MediaQuery.sizeOf(context);
      final origin = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: 1,
        height: 1,
      );
      try {
        final at = DateTime.fromMillisecondsSinceEpoch(message.receivedAt);
        final name = exportFileName(message.subject, at, format);
        final bytes = await _exportBytes(
          repository,
          message,
          format,
          remoteImages,
        );
        final saved = await _saveFile(name, format, bytes, origin);
        if (saved != null) notify('저장했습니다.\n$saved');
      } catch (error) {
        notify('내보내지 못했습니다.\n$error');
      }
    case MessageCommand.calendar:
      await copyForCalendar(context, message);
    case MessageCommand.copyAddress:
      await Clipboard.setData(ClipboardData(text: message.senderEmail));
      notify('주소를 복사했습니다. ${message.senderEmail}');
    case MessageCommand.openWeb:
      final uri = repository.source.webUri(message.threadId);
      if (uri != null &&
          !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        notify('브라우저를 열지 못했습니다.');
      }
  }
  return false;
}

/// 일정 앱에 붙여 넣을 글을 클립보드에 넣는다.
/// [selection]이 있으면 본문 대신 고른 글만 넣는다.
Future<void> copyForCalendar(
  BuildContext context,
  Message message, {
  String? selection,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final scope = RepositoryScope.of(context);
  final preferences = SessionScope.of(context).preferences;
  final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
  if (!preferences.calendarNoticeSeen) {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('일정용으로 복사'),
        content: const Text(
          '메일의 제목, 보낸 사람, 받은 시각, 본문을 클립보드에 복사합니다. '
          'AI Copy to Calendar를 열어 붙여 넣으면 일정으로 만들 수 있습니다.\n\n'
          '그 앱은 글을 해석할 때 외부 AI를 쓸 수 있습니다. '
          '보내면 안 되는 내용이 있으면 필요한 부분만 선택해 복사하세요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('복사'),
          ),
        ],
      ),
    );
    if (agreed != true) return;
    await preferences.markCalendarNoticeSeen();
  }
  try {
    final at = DateTime.fromMillisecondsSinceEpoch(message.receivedAt);
    final text =
        selection ?? (await scope.repository.loadBody(message.id)).text;
    await Clipboard.setData(
      ClipboardData(
        text: calendarText(
          subject: message.subject,
          from: MailAddress(message.senderEmail, message.senderName),
          at: at,
          text: text,
        ),
      ),
    );
    final now = scope.now();
    final sameDay = DateUtils.isSameDay(at, now);
    showNotice(
      messenger,
      '일정용 글을 복사했습니다. AI Copy to Calendar에 붙여 넣으세요.'
      '${sameDay ? '' : '\n${dayLabel(at, now)}에 받은 메일이므로 "내일" 같은 날짜는 등록 전에 확인하세요.'}',
      wide: wide,
    );
  } catch (error) {
    showNotice(messenger, '복사하지 못했습니다.\n$error', wide: wide);
  }
}

Future<MessageDocument> _loadDocument(
  MailRepository repository,
  Message message,
) async {
  final body = await repository.loadBody(message.id);
  return MessageDocument(
    subject: message.subject,
    from: MailAddress(message.senderEmail, message.senderName),
    at: DateTime.fromMillisecondsSinceEpoch(message.receivedAt),
    text: body.text,
    html: body.html,
  );
}

Future<Uint8List> _exportBytes(
  MailRepository repository,
  Message message,
  ExportFormat format,
  bool remoteImages,
) async => switch (format) {
  ExportFormat.eml => await repository.source.fetchRaw(message.id),
  ExportFormat.html => utf8.encode(
    (await _loadDocument(
      repository,
      message,
    )).toHtml(remoteImages: remoteImages),
  ),
  ExportFormat.text => utf8.encode(
    (await _loadDocument(repository, message)).toText(),
  ),
};

/// 컴퓨터에서는 저장할 위치를 묻고, 휴대폰에서는 공유 창을 띄운다.
/// 이 앱이 파일을 직접 저장했으면 그 경로를 돌려준다.
Future<String?> _saveFile(
  String name,
  ExportFormat format,
  Uint8List bytes,
  Rect origin,
) async {
  if (isDesktop) {
    final location = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: [
        XTypeGroup(label: format.label, extensions: [format.extension]),
      ],
    );
    if (location == null) return null;
    await File(location.path).writeAsBytes(bytes);
    return location.path;
  }
  final directory = await (await getTemporaryDirectory()).createTemp('export');
  try {
    final file = File('${directory.path}/$name');
    await file.writeAsBytes(bytes);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: format.mimeType)],
        sharePositionOrigin: origin,
      ),
    );
  } finally {
    await directory.delete(recursive: true);
  }
  return null;
}

class _FormatDialog extends StatelessWidget {
  const _FormatDialog();

  @override
  Widget build(BuildContext context) {
    return SimpleDialog(
      title: const Text('내보낼 형식'),
      children: [
        for (final format in ExportFormat.values)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            title: Text(format.label),
            subtitle: Text(format.note),
            onTap: () => Navigator.of(context).pop(format),
          ),
      ],
    );
  }
}

/// 마우스 오른쪽 버튼을 누른 자리에 메일 한 통의 메뉴를 띄운다.
Future<void> showMessageMenu(
  BuildContext context,
  Offset position,
  Message message,
) async {
  final command = await showMenu<MessageCommand>(
    context: context,
    position: menuPosition(context, position),
    items: messageMenuItems(message, commandsFor(context, message)),
  );
  if (command == null || !context.mounted) return;
  await runMessageCommand(context, command, message);
}

List<PopupMenuEntry<MessageCommand>> messageMenuItems(
  Message message,
  List<MessageCommand> commands,
) => [
  for (final (index, command) in commands.indexed) ...[
    if (index > 0 && command.startsSection) const PopupMenuDivider(),
    PopupMenuItem(
      value: command,
      height: 40,
      child: MenuLabel(command.iconFor(message), command.labelFor(message)),
    ),
  ],
];

/// 메일 한 통을 길게 눌렀을 때 아래에서 올라오는 메뉴.
Future<void> showMessageSheet(BuildContext context, Message message) async {
  final commands = commandsFor(context, message);
  final command = await showModalBottomSheet<MessageCommand>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: 480,
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
    ),
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitle(message.subject),
            for (final (index, command) in commands.indexed) ...[
              if (index > 0 && command.startsSection) const Divider(),
              ListTile(
                leading: Icon(command.iconFor(message)),
                title: Text(command.labelFor(message)),
                onTap: () => Navigator.of(context).pop(command),
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (command == null || !context.mounted) return;
  await runMessageCommand(context, command, message);
}

/// 메일 상세 화면 위쪽의 동작 버튼. 너비에 들어가는 만큼 버튼으로 보여주고
/// 나머지는 더 보기 메뉴에 넣는다.
class MessageToolbar extends StatelessWidget {
  const MessageToolbar({
    super.key,
    required this.message,
    required this.onCommand,
  });

  final Message message;
  final ValueChanged<MessageCommand> onCommand;

  static const _buttonWidth = 44.0;

  @override
  Widget build(BuildContext context) {
    final commands = commandsFor(context, message);
    return LayoutBuilder(
      builder: (context, constraints) {
        // 일정용 복사와 주소 복사, 웹에서 열기는 늘 메뉴에 두므로 메뉴 버튼 자리를 뺀다.
        final fits = (constraints.maxWidth / _buttonWidth).floor() - 1;
        final buttons = commands
            .where((c) => c.index < MessageCommand.calendar.index)
            .take(fits < 0 ? 0 : fits)
            .toList();
        final rest = commands.where((c) => !buttons.contains(c)).toList();
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            for (final command in buttons)
              SizedBox(
                width: _buttonWidth,
                child: IconButton(
                  tooltip: command.labelFor(message),
                  icon: Icon(command.iconFor(message), size: 22),
                  onPressed: () => onCommand(command),
                ),
              ),
            SizedBox(
              width: _buttonWidth,
              child: PopupMenuButton<MessageCommand>(
                tooltip: '더 보기',
                icon: const Icon(Icons.more_vert, size: 22),
                onSelected: onCommand,
                itemBuilder: (_) => messageMenuItems(message, rest),
              ),
            ),
          ],
        );
      },
    );
  }
}
