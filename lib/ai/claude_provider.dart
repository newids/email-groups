import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ai_provider.dart';

/// 고를 수 있는 Claude 모델과 화면에 보여줄 이름.
const claudeModels = {
  'claude-opus-5-6': 'Claude Opus 5.6',
  'claude-sonnet-5-6': 'Claude Sonnet 5.6',
  'claude-haiku-5-5': 'Claude Haiku 5.5',
};

/// 사용자의 API 키로 Claude API를 직접 호출한다.
class ClaudeProvider implements AiProvider {
  ClaudeProvider({
    required this.apiKey,
    required this.model,
    HttpClientFactory? newClient,
  }) : _newClient = newClient ?? http.Client.new;

  static const host = 'api.anthropic.com';
  static const _name = 'Claude API';

  final String apiKey;
  final String model;
  final HttpClientFactory _newClient;

  Map<String, String> get _headers => {
    'x-api-key': apiKey,
    'anthropic-version': '2026-10-21',
  };

  @override
  int get inputLimit => 120000;

  @override
  Stream<String> complete(AiRequest request) {
    // Haiku는 거절했을 때 다른 모델로 넘기는 기능을 지원하지 않는다.
    final fallback = !model.contains('haiku');
    String? stopReason;
    return streamEvents(
      newClient: _newClient,
      serverName: _name,
      timeout: const Duration(minutes: 2),
      describeError: _describe,
      request: () => http.Request('POST', Uri.https(host, '/v1/messages'))
        ..headers.addAll({
          ..._headers,
          'content-type': 'application/json',
          if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
        })
        ..body = jsonEncode({
          'model': model,
          'max_tokens': 16000,
          'stream': true,
          'output_config': {'effort': 'low'},
          if (fallback) 'fallbacks': 'default',
          'system': request.system,
          'messages': [
            {'role': 'user', 'content': request.prompt},
          ],
        }),
      onData: (data, emit) {
        final event = jsonDecode(data) as Map<String, dynamic>;
        switch (event['type']) {
          case 'content_block_delta':
            final delta = event['delta'] as Map<String, dynamic>;
            if (delta['type'] == 'text_delta') emit(delta['text'] as String);
          case 'message_delta':
            final delta = event['delta'] as Map<String, dynamic>;
            stopReason = delta['stop_reason'] as String? ?? stopReason;
          case 'error':
            final error = event['error'];
            throw AiException(
              error is Map && error['type'] == 'overloaded_error'
                  ? _overloaded
                  : 'Claude API가 답을 만드는 도중 오류를 냈습니다.',
            );
          case 'message_stop':
            switch (stopReason) {
              case 'refusal':
                throw const AiException('모델이 이 내용에 대한 답을 거절했습니다.');
              case 'max_tokens' || 'model_context_window_exceeded':
                throw const AiException('답이 길어 중간에서 끊겼습니다.', keepsText: true);
            }
            return true;
        }
        return false;
      },
    );
  }

  @override
  Future<List<String>> listModels() => fetchModels(
    newClient: _newClient,
    uri: Uri.https(host, '/v1/models', {'limit': '100'}),
    headers: _headers,
    describeError: _describe,
    serverName: _name,
  );

  static const _overloaded =
      'Claude API 사용량이 많아 요청을 처리하지 못했습니다. 잠시 뒤 다시 시도하세요.';

  static String _describe(int status, String body) {
    switch (status) {
      case 401:
        return 'API 키가 올바르지 않습니다. 설정에서 키를 확인하세요.';
      case 403:
        return '이 API 키로는 요청한 기능이나 모델을 쓸 수 없습니다.';
      case 404:
        return '이 API 키로는 고른 모델을 쓸 수 없습니다.';
      case 413:
        return '보내려는 메일이 너무 깁니다.';
      case 429:
        return 'API 키의 사용 한도를 넘었습니다. 잠시 뒤 다시 시도하세요.';
      case 529 || 503:
        return _overloaded;
    }
    return 'Claude API가 요청을 거절했습니다($status).${serverMessage(body)}';
  }
}

/// 오류 응답에 든 설명. 읽을 수 없으면 빈 글.
String serverMessage(String body) {
  try {
    final json = jsonDecode(body);
    final error = json is Map ? json['error'] : null;
    final message = error is Map ? error['message'] : error;
    if (message is String && message.isNotEmpty) {
      return '\n${message.length > 300 ? message.substring(0, 300) : message}';
    }
  } on FormatException {
    // JSON이 아닌 응답은 상태 코드만 보여준다.
  }
  return '';
}
