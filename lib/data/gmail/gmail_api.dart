import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../mail_source.dart';

/// 접근 토큰을 돌려준다. [forceRefresh]가 true면 캐시를 버리고 새로 받는다.
typedef AccessTokenProvider = Future<String> Function({bool forceRefresh});

class GmailApiException implements Exception {
  const GmailApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'Gmail API 오류 $statusCode: $message';
}

/// Gmail REST API 호출을 감싼다. 인증 헤더, 재시도, JSON 해석을 맡는다.
class GmailApi {
  GmailApi({
    required this._client,
    required this._accessToken,
    this.maxRetries = 5,
    Future<void> Function(Duration)? delay,
    Random? random,
  }) : _delay = delay ?? Future<void>.delayed,
       _random = random ?? Random();

  static const _base = 'gmail.googleapis.com';
  static const _root = '/gmail/v1/users/me';

  final http.Client _client;
  final AccessTokenProvider _accessToken;
  final int maxRetries;
  final Future<void> Function(Duration) _delay;
  final Random _random;

  Future<Map<String, dynamic>> getProfile() => _send('GET', '/profile');

  /// 조건에 맞는 메일 id를 한 페이지 가져온다.
  Future<Map<String, dynamic>> listMessages({
    String? query,
    List<String> labelIds = const [],
    String? pageToken,
    int maxResults = 100,
  }) => _send(
    'GET',
    '/messages',
    query: {
      'maxResults': ['$maxResults'],
      if (query != null) 'q': [query],
      if (labelIds.isNotEmpty) 'labelIds': labelIds,
      if (pageToken != null) 'pageToken': [pageToken],
    },
  );

  /// 메일 한 통을 가져온다. [format]은 metadata 또는 full.
  Future<Map<String, dynamic>> getMessage(
    String id, {
    required String format,
    List<String> metadataHeaders = const [],
  }) => _send(
    'GET',
    '/messages/$id',
    query: {
      'format': [format],
      if (metadataHeaders.isNotEmpty) 'metadataHeaders': metadataHeaders,
    },
  );

  Future<Map<String, dynamic>> listHistory({
    required String startHistoryId,
    String? pageToken,
  }) => _send(
    'GET',
    '/history',
    query: {
      'startHistoryId': [startHistoryId],
      'maxResults': ['500'],
      if (pageToken != null) 'pageToken': [pageToken],
    },
  );

  /// 메일 여러 통의 라벨을 한 번에 바꾼다. 한 번에 최대 1,000통.
  Future<void> batchModify({
    required List<String> ids,
    List<String> addLabelIds = const [],
    List<String> removeLabelIds = const [],
  }) async {
    await _send(
      'POST',
      '/messages/batchModify',
      body: {
        'ids': ids,
        if (addLabelIds.isNotEmpty) 'addLabelIds': addLabelIds,
        if (removeLabelIds.isNotEmpty) 'removeLabelIds': removeLabelIds,
      },
    );
  }

  /// 메일을 보낸다. 같은 메일이 두 번 가지 않도록 서버 오류에도 다시 보내지 않는다.
  Future<void> sendMessage({required String raw, String? threadId}) async {
    await _send(
      'POST',
      '/messages/send',
      body: {'raw': raw, 'threadId': ?threadId},
      retryServerErrors: false,
    );
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, List<String>>? query,
    Map<String, dynamic>? body,
    bool retryServerErrors = true,
  }) async {
    final uri = Uri.https(_base, '$_root$path', query);
    var refreshedToken = false;
    var attempt = 0;
    while (true) {
      final token = await _accessToken(forceRefresh: refreshedToken);
      final request = http.Request(method, uri)
        ..headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response = await http.Response.fromStream(
        await _client.send(request),
      );
      final status = response.statusCode;

      if (status >= 200 && status < 300) {
        if (response.bodyBytes.isEmpty) return const {};
        return jsonDecode(utf8.decode(response.bodyBytes))
            as Map<String, dynamic>;
      }

      if (status == 401) {
        // 토큰이 만료됐을 수 있으므로 한 번만 새로 받아 다시 시도한다.
        if (refreshedToken) throw const AuthRequiredException();
        refreshedToken = true;
        continue;
      }

      final reason = _errorReason(response);
      final retryable =
          status == 429 ||
          (status >= 500 && retryServerErrors) ||
          (status == 403 &&
              (reason == 'rateLimitExceeded' ||
                  reason == 'userRateLimitExceeded'));
      if (retryable && attempt < maxRetries) {
        // 지수 백오프에 무작위 지연을 더한다.
        final millis = 500 * (1 << attempt) + _random.nextInt(250);
        attempt++;
        await _delay(Duration(milliseconds: millis));
        continue;
      }
      if (status == 403 && reason == 'insufficientPermissions') {
        throw const AuthRequiredException('Gmail 접근 권한이 없습니다');
      }
      throw GmailApiException(status, _errorMessage(response));
    }
  }

  static Map<String, dynamic>? _errorBody(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic> && decoded['error'] is Map) {
        return (decoded['error'] as Map).cast<String, dynamic>();
      }
    } on FormatException {
      // JSON이 아닌 오류 응답은 상태 코드만으로 처리한다.
    }
    return null;
  }

  static String? _errorReason(http.Response response) {
    final errors = _errorBody(response)?['errors'];
    if (errors is List && errors.isNotEmpty && errors.first is Map) {
      return (errors.first as Map)['reason'] as String?;
    }
    return null;
  }

  static String _errorMessage(http.Response response) =>
      _errorBody(response)?['message'] as String? ??
      response.reasonPhrase ??
      '';
}
