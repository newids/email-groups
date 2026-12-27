import 'dart:convert';

import 'package:drift/native.dart';
import 'package:email_groups/accounts/mail_account.dart';
import 'package:email_groups/accounts/mail_providers.dart';
import 'package:email_groups/auth/auth_provider.dart';
import 'package:email_groups/auth/desktop_oauth.dart';
import 'package:email_groups/auth/session_controller.dart';
import 'package:email_groups/auth/token_store.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/gmail/gmail_source.dart';
import 'package:email_groups/data/imap/imap_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 정해 둔 주소로 로그인되는 가짜 로그인.
class _FakeAuth implements AuthProvider {
  _FakeAuth(this.store, this.nextEmail);

  final TokenStore store;
  final String? Function() nextEmail;

  @override
  bool get isSupported => true;
  @override
  bool get isConfigured => true;
  @override
  bool get canCancelSignIn => true;
  @override
  void cancelSignIn() {}
  @override
  Future<String?> restore() => store.read();
  @override
  Future<String?> signIn() async {
    final email = nextEmail();
    if (email != null) await store.write('token-of-$email');
    return email;
  }

  @override
  Future<String> accessToken({bool forceRefresh = false}) async =>
      (await store.read())!;
  @override
  Future<void> signOut() => store.delete();
}

void main() {
  late AppDatabase db;
  late Map<String, MemoryTokenStore> stores;
  String? email;

  SessionController controller() => SessionController(
    db: db,
    authFactory: (kind, store) => _FakeAuth(store, () => email),
    storeFactory: (name) => stores.putIfAbsent(name, MemoryTokenStore.new),
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    stores = {};
  });
  tearDown(() => db.close());

  test('계정을 여러 개 두고 바꾸며, 다시 켜면 마지막 계정을 연다', () async {
    final session = controller();
    await session.restore();
    expect(session.active, isNull);

    email = 'one@gmail.example';
    expect(await session.addWithSignIn(providerById('gmail')), isTrue);
    expect(session.repository!.source, isA<GmailSource>());
    await Future<void>.delayed(const Duration(milliseconds: 5));
    email = 'two@outlook.example';
    await session.addWithSignIn(providerById('outlook'));
    expect(session.active!.id, 'outlook:two@outlook.example');
    final outlook = session.repository!.source as ImapSource;
    expect(outlook.account.imap!.host, 'outlook.office365.com');
    expect(await outlook.credential.secret(), 'token-of-two@outlook.example');
    expect(outlook.savesSentMail, isTrue);

    // 취소하면 아무것도 바뀌지 않는다.
    email = null;
    expect(await session.addWithSignIn(providerById('gmail')), isFalse);
    expect(session.accounts, hasLength(2));

    await Future<void>.delayed(const Duration(milliseconds: 5));
    await session.select('gmail:one@gmail.example');
    expect(session.repository!.accountId, 'gmail:one@gmail.example');

    final next = controller();
    await next.restore();
    expect(next.accounts.map((a) => a.email), [
      'one@gmail.example',
      'two@outlook.example',
    ]);
    expect(next.active!.email, 'one@gmail.example');
    expect(next.repository!.accountId, 'gmail:one@gmail.example');
  });

  test('계정을 빼면 로그인 정보와 메일을 지우고 남은 계정을 연다', () async {
    final session = controller();
    await session.restore();
    email = 'one@gmail.example';
    await session.addWithSignIn(providerById('gmail'));
    await session.useSampleData();
    await session.repository!.syncInitial();
    expect(session.accounts, hasLength(2));

    await session.remove('gmail:one@gmail.example');
    expect(stores['gmail:one@gmail.example']!.value, isNull);
    expect(session.active!.kind, AccountKind.sample);
    expect(await db.allAccounts(), isEmpty);

    await session.remove(MailAccount.sample.id);
    expect(session.repository, isNull);
    expect(await db.select(db.messages).get(), isEmpty);
  });

  test('Microsoft 로그인은 id_token에서 주소를 얻고 바뀐 재발급 토큰을 보관한다', () async {
    final store = MemoryTokenStore();
    var refreshed = 0;
    late Uri opened;
    final auth = DesktopOAuth(
      config: OAuthConfig.microsoft(clientId: 'client'),
      store: store,
      openBrowser: (uri) async {
        opened = uri;
        final callback = Uri.parse(uri.queryParameters['redirect_uri']!)
            .replace(
              queryParameters: {
                'code': 'c',
                'state': uri.queryParameters['state'],
              },
            );
        Future<void>(() => http.get(callback));
        return true;
      },
      httpClient: MockClient((request) async {
        expect(request.url.host, 'login.microsoftonline.com');
        expect(request.bodyFields.containsKey('client_secret'), isFalse);
        if (request.bodyFields['grant_type'] == 'refresh_token') refreshed++;
        final claims = base64Url.encode(
          utf8.encode(jsonEncode({'email': 'me@outlook.example'})),
        );
        return http.Response(
          jsonEncode({
            'access_token': 'a$refreshed',
            'refresh_token': 'r$refreshed',
            'id_token': 'h.$claims.s',
            'expires_in': 3600,
          }),
          200,
        );
      }),
    );
    expect(await auth.signIn(), 'me@outlook.example');
    expect(
      opened.queryParameters['redirect_uri'],
      startsWith('http://localhost:'),
    );
    expect(opened.queryParameters['scope'], contains('IMAP.AccessAsUser.All'));
    expect(store.value, contains('"r0"'));
    expect(await auth.accessToken(forceRefresh: true), 'a1');
    expect(store.value, contains('"r1"'));
  });
}
