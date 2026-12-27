import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// AI에 보낼 한 번의 요청. 이전 대화는 이어 붙이지 않는다.
class AiRequest {
  const AiRequest({required this.system, required this.prompt});

  /// 앱이 정한 규칙.
  final String system;

  /// 메일 내용과 사용자가 적은 글.
  final String prompt;
}

/// 화면에 그대로 보여줄 수 있는 AI 오류.
class AiException implements Exception {
  const AiException(this.message, {this.keepsText = false});

  final String message;

  /// 그때까지 받은 글을 그대로 써도 되는지. 답이 길이 제한에 걸린 경우만 해당한다.
  final bool keepsText;

  @override
  String toString() => message;
}

/// 글을 만들어 주는 모델 서버.
abstract class AiProvider {
  /// 한 번에 보낼 메일 본문의 최대 글자 수.
  int get inputLimit;

  /// 답을 받는 대로 조각으로 흘려보낸다. 구독을 취소하면 연결을 끊는다.
  Stream<String> complete(AiRequest request);

  /// 연결을 확인하고 쓸 수 있는 모델 이름을 돌려준다. 모델을 실행하지는 않는다.
  Future<List<String>> listModels();
}

typedef HttpClientFactory = http.Client Function();

/// 요청을 보내고 응답 줄(SSE)의 data 값을 [onData]에 넘긴다.
/// [onData]가 true를 돌려주면 답이 정상으로 끝난 것이다.
Stream<String> streamEvents({
  required HttpClientFactory newClient,
  required http.Request Function() request,
  required String Function(int status, String body) describeError,
  required bool Function(String data, void Function(String text) emit) onData,
  required String serverName,
  required Duration timeout,
}) {
  late final StreamController<String> controller;
  http.Client? client;
  var cancelled = false;

  Future<void> run() async {
    final connection = client = newClient();
    try {
      // 키나 메일 내용이 다른 주소로 넘어가지 않도록 이동 응답은 따르지 않는다.
      final response = await connection
          .send(request()..followRedirects = false)
          .timeout(timeout);
      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString().timeout(timeout);
        throw AiException(describeError(response.statusCode, body));
      }
      var finished = false;
      final lines = response.stream
          .timeout(timeout)
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final line in lines) {
        if (cancelled) return;
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data.isEmpty) continue;
        if (onData(data, controller.add)) {
          finished = true;
          break;
        }
      }
      if (!finished && !cancelled) {
        throw const AiException('답을 받는 도중 연결이 끊겼습니다.');
      }
    } catch (error, stack) {
      if (!cancelled) {
        controller.addError(connectionError(error, serverName), stack);
      }
    } finally {
      connection.close();
      if (!cancelled) await controller.close();
    }
  }

  controller = StreamController<String>(
    onListen: run,
    onCancel: () {
      cancelled = true;
      client?.close();
    },
  );
  return controller.stream;
}

/// 모델 목록을 받아 온다. 두 서비스 모두 `data[].id` 형식으로 답한다.
Future<List<String>> fetchModels({
  required HttpClientFactory newClient,
  required Uri uri,
  required Map<String, String> headers,
  required String Function(int status, String body) describeError,
  required String serverName,
}) async {
  final client = newClient();
  const timeout = Duration(seconds: 15);
  try {
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(headers);
    final response = await client.send(request).timeout(timeout);
    final body = await response.stream.bytesToString().timeout(timeout);
    if (response.statusCode != 200) {
      throw AiException(describeError(response.statusCode, body));
    }
    final json = jsonDecode(body);
    final data = json is Map ? json['data'] : null;
    // 받아 둔 모델이 없으면 data를 null로 보내는 서버가 있다.
    if (json is! Map || (data != null && data is! List)) {
      throw const FormatException();
    }
    return [
      for (final item in (data as List?) ?? const [])
        if (item is Map && item['id'] is String) item['id'] as String,
    ];
  } catch (error) {
    throw connectionError(error, serverName);
  } finally {
    client.close();
  }
}

AiException connectionError(Object error, String serverName) => switch (error) {
  AiException() => error,
  TimeoutException() => AiException('$serverName에서 응답이 없습니다.'),
  HandshakeException() => AiException('$serverName의 보안 인증서를 확인하지 못했습니다.'),
  SocketException() ||
  http.ClientException() => AiException('$serverName에 연결하지 못했습니다.'),
  FormatException() || TypeError() => AiException('$serverName의 응답을 읽지 못했습니다.'),
  _ => AiException('요청을 마치지 못했습니다. $error'),
};
