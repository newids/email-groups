import 'dart:convert';
import 'dart:io';

import 'package:email_groups/auth/desktop_google_auth.dart';
import 'package:email_groups/auth/token_store.dart';
import 'package:email_groups/data/mail_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _MemoryStore implements TokenStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> delete() async => value = null;
}

/// 브라우저 대신 로컬 주소로 결과를 돌려보낸다.
Future<String> _visit(Uri uri) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(uri);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return '${response.statusCode} $body';
  } finally {
    client.close();
  }
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  late _MemoryStore store;
  late List<http.Request> requests;
  late DateTime now;
  var refreshCount = 0;
  var grantValid = true;

  late final client = MockClient((request) async {
    requests.add(request);
    if (request.url.path == '/token') {
      final fields = request.bodyFields;
      if (fields['grant_type'] == 'authorization_code') {
        return _json({
          'access_token': 'access-1',
          'refresh_token': 'refresh-1',
          'expires_in': 3600,
        });
      }
      if (!grantValid) return _json({'error': 'invalid_grant'}, 400);
      refreshCount++;
      return _json({
        'access_token': 'access-r$refreshCount',
        'expires_in': 3600,
      });
    }
    if (request.url.path.endsWith('/profile')) {
      return _json({'emailAddress': 'me@mail.example', 'historyId': '1'});
    }
    if (request.url.path == '/revoke') return http.Response('', 200);
    return http.Response('', 404);
  });

  DesktopGoogleAuth auth({
    required Future<bool> Function(Uri) openBrowser,
    Duration timeout = const Duration(seconds: 5),
  }) => DesktopGoogleAuth(
    clientId: 'client-id',
    clientSecret: 'client-secret',
    httpClient: client,
    store: store,
    openBrowser: openBrowser,
    now: () => now,
    signInTimeout: timeout,
  );

  setUp(() {
    store = _MemoryStore();
    requests = [];
    now = DateTime(2026, 12, 21, 15);
    refreshCount = 0;
    grantValid = true;
  });

  test('브라우저 로그인 결과를 받아 토큰으로 바꾸고 보관한다', () async {
    late Uri authUri;
    late String page;
    late String wrongState;
    final a = auth(
      openBrowser: (uri) async {
        authUri = uri;
        final redirect = Uri.parse(uri.queryParameters['redirect_uri']!);
        // state가 다른 요청은 받아들이지 않는다.
        wrongState = await _visit(
          redirect.replace(queryParameters: {'code': 'x', 'state': 'wrong'}),
        );
        page = await _visit(
          redirect.replace(
            queryParameters: {
              'code': 'auth-code',
              'state': uri.queryParameters['state']!,
            },
          ),
        );
        return true;
      },
    );

    expect(await a.signIn(), 'me@mail.example');
    expect(wrongState, startsWith('404'));
    expect(page, contains('로그인이 끝났습니다'));

    final query = authUri.queryParameters;
    expect(authUri.host, 'accounts.google.com');
    expect(query['client_id'], 'client-id');
    expect(query['response_type'], 'code');
    expect(query['code_challenge_method'], 'S256');
    expect(query['scope'], 'https://www.googleapis.com/auth/gmail.modify');
    expect(query['redirect_uri'], startsWith('http://127.0.0.1:'));

    final exchange = requests.first.bodyFields;
    expect(exchange['code'], 'auth-code');
    expect(exchange['client_secret'], 'client-secret');
    expect(exchange['redirect_uri'], query['redirect_uri']);
    expect(exchange['code_verifier']!.length, greaterThanOrEqualTo(43));
    expect(requests[1].headers['Authorization'], 'Bearer access-1');

    expect(jsonDecode(store.value!), {
      'refresh_token': 'refresh-1',
      'email': 'me@mail.example',
    });

    // 로그인 뒤에는 로컬 주소가 닫혀 있다.
    await expectLater(
      _visit(Uri.parse(query['redirect_uri']!)),
      throwsA(isA<SocketException>()),
    );
  });

  test('토큰은 만료 전까지 다시 쓰고, 만료되거나 요청하면 새로 받는다', () async {
    store.value = jsonEncode({
      'refresh_token': 'refresh-1',
      'email': 'me@mail.example',
    });
    final a = auth(openBrowser: (_) async => true);
    expect(await a.restore(), 'me@mail.example');

    expect(await a.accessToken(), 'access-r1');
    expect(await a.accessToken(), 'access-r1');
    expect(refreshCount, 1);

    now = now.add(const Duration(minutes: 59, seconds: 30));
    expect(await a.accessToken(), 'access-r2');
    expect(await a.accessToken(forceRefresh: true), 'access-r3');
    expect(requests.last.bodyFields['refresh_token'], 'refresh-1');
  });

  test('재발급 토큰이 무효가 되면 보관한 정보를 지우고 로그인을 요구한다', () async {
    store.value = jsonEncode({
      'refresh_token': 'refresh-1',
      'email': 'me@mail.example',
    });
    final a = auth(openBrowser: (_) async => true);
    await a.restore();
    grantValid = false;

    await expectLater(a.accessToken(), throwsA(isA<AuthRequiredException>()));
    expect(store.value, isNull);
    await expectLater(a.accessToken(), throwsA(isA<AuthRequiredException>()));
  });

  test('취소하거나 시간 안에 끝내지 않으면 null을 돌려준다', () async {
    late DesktopGoogleAuth a;
    a = auth(
      openBrowser: (_) async {
        Future<void>.delayed(const Duration(milliseconds: 50), a.cancelSignIn);
        return true;
      },
    );
    expect(await a.signIn(), isNull);
    expect(store.value, isNull);

    final slow = auth(
      openBrowser: (_) async => true,
      timeout: const Duration(milliseconds: 100),
    );
    expect(await slow.signIn(), isNull);

    final denied = auth(
      openBrowser: (uri) async {
        final redirect = Uri.parse(uri.queryParameters['redirect_uri']!);
        final page = await _visit(
          redirect.replace(
            queryParameters: {
              'error': 'access_denied',
              'state': uri.queryParameters['state']!,
            },
          ),
        );
        expect(page, contains('로그인이 취소되었습니다'));
        return true;
      },
    );
    expect(await denied.signIn(), isNull);
    expect(requests, isEmpty);
  });

  test('로그아웃하면 보관한 정보를 지우고 Google에 권한 회수를 요청한다', () async {
    store.value = jsonEncode({
      'refresh_token': 'refresh-1',
      'email': 'me@mail.example',
    });
    final a = auth(openBrowser: (_) async => true);
    await a.restore();
    await a.signOut();

    expect(store.value, isNull);
    expect(requests.single.url.path, '/revoke');
    expect(requests.single.bodyFields['token'], 'refresh-1');
    await expectLater(a.accessToken(), throwsA(isA<AuthRequiredException>()));
  });

  test('잘못 보관된 정보는 지우고 로그인 안 된 상태로 시작한다', () async {
    store.value = '깨진 값';
    final a = auth(openBrowser: (_) async => true);
    expect(await a.restore(), isNull);
    expect(store.value, isNull);
  });

  test('파일 보관소는 소유자만 읽을 수 있는 파일에 쓰고 지운다', () async {
    final dir = await Directory.systemTemp.createTemp('token_store_test');
    addTearDown(() => dir.delete(recursive: true));
    final files = FileTokenStore(directory: () async => dir);

    expect(await files.read(), isNull);
    await files.write('{"a":1}');
    expect(await files.read(), '{"a":1}');

    final file = File('${dir.path}/google_auth.json');
    // 권한의 마지막 여섯 비트(그룹, 기타)가 모두 꺼져 있어야 한다.
    expect(file.statSync().mode & 0x3f, 0);

    await files.delete();
    expect(await files.read(), isNull);
    await files.delete();
  });
}
