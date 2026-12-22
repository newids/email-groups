import 'package:material_ui/material_ui.dart';

import '../domain/mail_message.dart';

/// 화면 트리 아래로 현재 목록 조건을 전달한다.
class FilterScope extends InheritedNotifier<ValueNotifier<MailFilter>> {
  const FilterScope({
    super.key,
    required ValueNotifier<MailFilter> filter,
    this.searchFocus,
    required super.child,
  }) : super(notifier: filter);

  /// 단축키로 검색란에 초점을 옮길 때 쓴다. 검색란이 하나만 보일 때만 지정한다.
  final FocusNode? searchFocus;

  static FocusNode? searchFocusOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FilterScope>()!.searchFocus;

  static ValueNotifier<MailFilter> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FilterScope>()!.notifier!;
}

const _categoryLabels = {
  MailCategory.primary: '기본',
  MailCategory.promotions: '프로모션',
  MailCategory.social: '소셜',
  MailCategory.updates: '업데이트',
};

const _periodLabels = {7: '최근 7일', 30: '최근 30일', 90: '최근 90일'};

/// 검색어 입력란과 조건 선택 버튼.
class FilterBar extends StatefulWidget {
  const FilterBar({super.key});

  @override
  State<FilterBar> createState() => _FilterBarState();
}

class _FilterBarState extends State<FilterBar> {
  final _controller = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 다른 탭에서 바꾼 검색어를 이 탭의 입력란에도 반영한다.
    final query = FilterScope.of(context).value.query;
    if (_controller.text != query) _controller.text = query;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final notifier = FilterScope.of(context);
    final filter = notifier.value;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 44,
              child: TextField(
                controller: _controller,
                focusNode: FilterScope.searchFocusOf(context),
                textInputAction: TextInputAction.search,
                onChanged: (text) =>
                    notifier.value = notifier.value.copyWith(query: text),
                decoration: InputDecoration(
                  hintText: '발신자, 제목 검색',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: filter.query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '검색어 지우기',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _controller.clear();
                            notifier.value = notifier.value.copyWith(query: '');
                          },
                        ),
                  filled: true,
                  fillColor: scheme.surfaceContainer,
                  contentPadding: EdgeInsets.zero,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '조건',
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              constraints: const BoxConstraints(maxWidth: 480),
              builder: (_) => _FilterSheet(notifier: notifier),
            ),
            icon: Badge(
              isLabelVisible: filter.optionCount > 0,
              label: Text('${filter.optionCount}'),
              child: const Icon(Icons.tune),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterSheet extends StatelessWidget {
  const _FilterSheet({required this.notifier});

  final ValueNotifier<MailFilter> notifier;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<MailFilter>(
      valueListenable: notifier,
      builder: (context, filter, _) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('안 읽은 메일만'),
                value: filter.unreadOnly,
                onChanged: (v) =>
                    notifier.value = filter.copyWith(unreadOnly: v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('첨부 있는 메일만'),
                value: filter.attachmentOnly,
                onChanged: (v) =>
                    notifier.value = filter.copyWith(attachmentOnly: v),
              ),
              const SizedBox(height: 8),
              Text('기간', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: const Text('전체'),
                    selected: filter.withinDays == null,
                    onSelected: (_) => notifier.value = filter.copyWith(
                      withinDays: () => null,
                    ),
                  ),
                  for (final entry in _periodLabels.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: filter.withinDays == entry.key,
                      onSelected: (_) => notifier.value = filter.copyWith(
                        withinDays: () => entry.key,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('분류', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: const Text('전체'),
                    selected: filter.category == null,
                    onSelected: (_) =>
                        notifier.value = filter.copyWith(category: () => null),
                  ),
                  for (final entry in _categoryLabels.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: filter.category == entry.key,
                      onSelected: (_) => notifier.value = filter.copyWith(
                        category: () => entry.key,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: filter.optionCount == 0
                      ? null
                      : () => notifier.value = MailFilter(query: filter.query),
                  child: const Text('조건 모두 해제'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
