import 'package:flutter/foundation.dart';

import '../ai/ai_provider.dart';
import '../ai/claude_provider.dart';
import '../ai/local_provider.dart';
import '../auth/token_store.dart';
import '../data/database.dart';

/// 메일 줄을 옆으로 밀었을 때 실행할 동작.
enum SwipeAction {
  toggleRead('읽음 / 읽지 않음'),
  archive('보관'),
  trash('삭제'),
  none('사용 안 함');

  const SwipeAction(this.label);

  final String label;
}

/// AI 요청을 처리할 곳.
enum AiKind { claude, local }

/// 이 기기에 저장하는 설정. 모든 계정에 함께 적용한다.
class Preferences extends ChangeNotifier {
  Preferences(this._db, this._keyStore);

  final AppDatabase _db;

  /// API 키는 설정 값과 따로 보안 저장소에 둔다.
  final TokenStore _keyStore;

  Map<String, String> _values = {};
  String? _apiKey;

  /// 시험에서 가짜 모델을 넣을 때 쓴다.
  @visibleForTesting
  AiProvider? testProvider;

  Future<void> load() async {
    _values = await _db.allSettings();
    _apiKey = await _keyStore.read();
    notifyListeners();
  }

  Future<void> _set(String name, String? value) async {
    if (value == null) {
      _values.remove(name);
    } else {
      _values[name] = value;
    }
    notifyListeners();
    await _db.saveSetting(name, value);
  }

  SwipeAction _swipe(String name, SwipeAction fallback) =>
      SwipeAction.values.asNameMap()[_values[name]] ?? fallback;

  SwipeAction get swipeRight => _swipe('swipe.right', SwipeAction.toggleRead);
  SwipeAction get swipeLeft => _swipe('swipe.left', SwipeAction.trash);
  Future<void> setSwipeRight(SwipeAction v) => _set('swipe.right', v.name);
  Future<void> setSwipeLeft(SwipeAction v) => _set('swipe.left', v.name);

  /// 일정용 복사를 처음 쓸 때 보여주는 안내를 봤는지.
  bool get calendarNoticeSeen => _values['calendar.notice'] == 'seen';
  Future<void> markCalendarNoticeSeen() => _set('calendar.notice', 'seen');

  AiKind get aiKind =>
      AiKind.values.asNameMap()[_values['ai.kind']] ?? AiKind.claude;
  Future<void> setAiKind(AiKind v) => _set('ai.kind', v.name);

  String get claudeModel {
    final saved = _values['ai.claude.model'];
    return claudeModels.containsKey(saved) ? saved! : claudeModels.keys.first;
  }

  Future<void> setClaudeModel(String v) => _set('ai.claude.model', v);

  bool get hasApiKey => _apiKey != null;
  String? get apiKey => _apiKey;

  Future<void> setApiKey(String? value) async {
    _apiKey = value;
    notifyListeners();
    await (value == null ? _keyStore.delete() : _keyStore.write(value));
  }

  Uri? get localAddress => switch (_values['ai.local.address']) {
    final value? => Uri.tryParse(value),
    null => null,
  };
  String? get localModel => _values['ai.local.model'];

  Future<void> setLocal(Uri address, String? model) async {
    await _set('ai.local.address', '$address');
    await _set('ai.local.model', model);
  }

  /// 지금 설정으로 메일 내용을 보내게 되는 곳.
  String? get aiDestination => switch (aiKind) {
    AiKind.claude => ClaudeProvider.host,
    AiKind.local => localAddress?.authority,
  };

  /// 지금 설정으로 쓸 모델. 설정이 덜 됐으면 null.
  AiProvider? get aiProvider {
    if (testProvider != null) return testProvider;
    switch (aiKind) {
      case AiKind.claude:
        final key = _apiKey;
        return key == null
            ? null
            : ClaudeProvider(apiKey: key, model: claudeModel);
      case AiKind.local:
        final address = localAddress;
        final model = localModel;
        return address == null || model == null
            ? null
            : LocalProvider(address: address, model: model);
    }
  }

  /// [accountId]의 메일을 지금 정해진 곳으로 보내도 된다고 동의했는지.
  /// 보내는 곳이 바뀌면 다시 동의를 받아야 한다.
  bool aiAllowed(String accountId) {
    final destination = aiDestination;
    return destination != null &&
        _values['ai.allowed:$accountId'] == destination;
  }

  Future<void> setAiAllowed(String accountId, bool allowed) =>
      _set('ai.allowed:$accountId', allowed ? aiDestination : null);

  /// 계정을 뺄 때 그 계정의 동의 기록을 지운다.
  Future<void> forgetAccount(String accountId) =>
      _set('ai.allowed:$accountId', null);
}
