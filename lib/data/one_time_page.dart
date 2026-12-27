import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// 브라우저에 문서를 한 번만 보여주는 로컬 주소를 연다.
///
/// 메일 내용을 임시 파일로 남기지 않기 위해 쓴다. 주소에는 추측할 수 없는 값이
/// 들어가고, 이 기기에서만 접속할 수 있으며, 한 번 보여주면 닫힌다.
Future<Uri> serveOnce(
  String html, {
  Duration timeout = const Duration(minutes: 1),
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final token = randomToken();
  final timer = Timer(timeout, () => server.close(force: true));
  server.listen((request) async {
    final response = request.response;
    try {
      if (request.method != 'GET' || request.uri.path != '/$token') {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      timer.cancel();
      unawaited(server.close());
      response.headers
        ..contentType = ContentType.html
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Referrer-Policy', 'no-referrer');
      response.add(utf8.encode(html));
      await response.close();
    } catch (_) {
      // 브라우저가 먼저 연결을 끊은 경우다.
    }
  });
  return Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: server.port,
    path: '/$token',
  );
}

String randomToken() {
  final random = Random.secure();
  return base64Url
      .encode(List.generate(18, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}
