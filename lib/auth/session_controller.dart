import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../accounts/mail_account.dart';
import '../accounts/mail_providers.dart';
import '../data/database.dart';
import '../data/fake_mail_source.dart';
import '../data/gmail/gmail_api.dart';
import '../data/gmail/gmail_source.dart';
import '../data/imap/imap_connection.dart';
import '../data/imap/imap_source.dart';
import '../data/mail_repository.dart';
import '../data/mail_source.dart';
import '../settings/preferences.dart';
import 'auth_provider.dart';
import 'token_store.dart';

typedef AuthFactory = AuthProvider? Function(
  AccountKind kind,
  TokenStore store,
);

/// 연결한 메일 계정들과 지금 보고 있는 계정을 관리한다.
/// 보고 있는 계정이 정해지면 [repository]가 채워진다.
class SessionController extends ChangeNotifier {
  SessionController({
    required this.db,
    AuthFactory? authFactory,
    TokenStore Function(String name)? storeFactory,
  }) : _authFactory = authFactory ?? createAuthProvider,
       _storeFactory = storeFactory ?? createTokenStore;

  /// 시험처럼 저장소를 미리 정해 두고 시작할 때 쓴다.
  SessionController.withRepository(
    MailRepository repository, {
    MailAccount account = MailAccount.sample,
  }) : db = repository.db,
       _authFactory = createAuthProvider,
       _storeFactory = ((_) => MemoryTokenStore()),
       _restoring = false {
    _accounts.add(account);
    _active = account;
    _repositories[account.id] = repository;
  }

  final AppDatabase db;

  /// 이 기기의 앱 설정. 바뀌면 화면도 함께 갱신한다.
  late final Preferences preferences = Preferences(
    db,
    _storeFactory('ai-claude'),
  )..addListener(notifyListeners);

  final AuthFactory _authFactory;
  final TokenStore Function(String name) _storeFactory;

  final List<MailAccount> _accounts = [];
  final Map<String, MailRepository> _repositories = {};
  final Map<String, AuthProvider> _auths = {};
  MailAccount? _active;
  bool _restoring = true;
  AuthProvider? _signingIn;
  late final http.Client _http = http.Client();

  List<MailAccount> get accounts => List.unmodifiable(_accounts);

  /// 지금 보고 있는 계정.
  MailAccount? get active => _active;

  MailRepository? get repository => _repositories[_active?.id];

  /// 앱을 켠 직후 저장된 계정을 불러오는 중인지.
  bool get restoring => _restoring;

  /// 저장된 계정을 불러오고 마지막으로 본 계정을 연다.
  Future<void> restore() async {
    await preferences.load();
    final rows = await db.allAccounts();
    _accounts.addAll([for (final row in rows) MailAccount.fromRow(row)]);
    if (rows.isNotEmpty) {
      final last = rows.reduce((a, b) => b.lastUsedAt > a.lastUsedAt ? b : a);
      await _open(_accounts.firstWhere((a) => a.id == last.id));
    }
    _restoring = false;
    notifyListeners();
  }

  /// 이 기기와 빌드에서 [kind] 계정을 추가할 수 없으면 그 이유, 있으면 null.
  String? unavailableReason(AccountKind kind) {
    if (!kind.usesOAuth) return null;
    final auth = _authFactory(kind, MemoryTokenStore());
    if (auth == null || !auth.isSupported) {
      return '이 기기에서는 아직 지원하지 않습니다.';
    }
    if (!auth.isConfigured) return '이 빌드에는 클라이언트 ID가 들어 있지 않습니다.';
    // 휴대폰의 Google 로그인은 한 번에 한 계정의 권한만 다룬다.
    if (!auth.canCancelSignIn && _accounts.any((a) => a.kind == kind)) {
      return '휴대폰에서는 한 계정만 연결할 수 있습니다.';
    }
    return null;
  }

  /// 진행 중인 브라우저 로그인을 취소할 수 있는지.
  bool get canCancelSignIn => _signingIn?.canCancelSignIn ?? false;

  void cancelSignIn() => _signingIn?.cancelSignIn();

  /// 로그인 화면을 띄워 계정을 추가한다. 추가했으면 true, 취소했으면 false.
  /// 이미 있는 계정으로 로그인하면 로그인 정보만 새로 바꾼다.
  Future<bool> addWithSignIn(MailProvider provider) async {
    // 주소를 알기 전이라 임시로 받아 두었다가 계정별 보관소로 옮긴다.
    final temporary = MemoryTokenStore();
    final auth = _authFactory(provider.kind, temporary);
    if (auth == null) throw StateError('이 기기에서는 지원하지 않습니다.');
    _signingIn = auth;
    notifyListeners();
    try {
      final email = await auth.signIn();
      if (email == null) return false;
      final prefix = provider.kind == AccountKind.google ? 'gmail' : 'outlook';
      final id = '$prefix:${email.toLowerCase()}';
      if (!auth.canCancelSignIn &&
          _accounts.any((a) => a.kind == provider.kind && a.id != id)) {
        throw StateError('휴대폰에서는 ${provider.name} 계정을 하나만 연결할 수 있습니다.');
      }
      if (temporary.value case final value?) {
        await _storeFactory(id).write(value);
      }
      await _close(id);
      await _add(
        MailAccount(
          id: id,
          kind: provider.kind,
          providerId: provider.id,
          email: email,
          imap: provider.imap,
          smtp: smtpFor(provider, email),
        ),
      );
      return true;
    } finally {
      _signingIn = null;
      notifyListeners();
    }
  }

  /// 비밀번호로 연결하는 계정을 추가한다. 먼저 두 서버에 로그인해 본다.
  Future<void> addWithPassword(MailAccount account, String password) async {
    final verified = await verifyImapAccount(
      account,
      MailCredential.password(password),
    );
    await _storeFactory(verified.id).write(password);
    await _close(verified.id);
    await _add(verified);
  }

  /// 메일 계정 없이 샘플 데이터를 연다. 앱을 다시 켜면 목록에서 사라진다.
  Future<void> useSampleData() async {
    if (!_accounts.any((a) => a.id == MailAccount.sample.id)) {
      _accounts.add(MailAccount.sample);
    }
    await select(MailAccount.sample.id);
  }

  Future<void> _add(MailAccount account) async {
    final index = _accounts.indexWhere((a) => a.id == account.id);
    if (index < 0) {
      _accounts.add(account);
    } else {
      _accounts[index] = account;
    }
    await db.saveAccount(account.toRow(DateTime.now()));
    await select(account.id);
  }

  /// 보고 있는 계정을 바꾼다.
  Future<void> select(String accountId) async {
    final account = _accounts.firstWhere((a) => a.id == accountId);
    await _open(account);
    notifyListeners();
    await db.touchAccount(accountId, DateTime.now());
  }

  Future<void> _open(MailAccount account) async {
    if (!_repositories.containsKey(account.id)) {
      final source = await _createSource(account);
      _repositories[account.id] ??= MailRepository(db: db, source: source);
    }
    _active = account;
  }

  Future<MailSource> _createSource(MailAccount account) async {
    if (account.kind == AccountKind.sample) return FakeMailSource();
    final store = _storeFactory(account.id);
    if (account.kind == AccountKind.imap) {
      return _imapSource(account, MailCredential.stored(store.read));
    }
    final auth = _authFactory(account.kind, store);
    if (auth == null) throw StateError('이 기기에서는 지원하지 않는 계정입니다.');
    _auths[account.id] = auth;
    // 저장된 로그인 정보가 없거나 만료됐으면 동기화할 때 오류로 알린다.
    await auth.restore();
    if (account.kind == AccountKind.microsoft) {
      return _imapSource(account, MailCredential.oauth(auth.accessToken));
    }
    return GmailSource(
      api: GmailApi(client: _http, accessToken: auth.accessToken),
      email: account.email,
    );
  }

  ImapSource _imapSource(MailAccount account, MailCredential credential) =>
      ImapSource(
        account: account,
        credential: credential,
        savesSentMail: providerById(account.providerId).savesSentMail,
      );

  Future<void> _close(String accountId) async {
    final repository = _repositories.remove(accountId);
    _auths.remove(accountId);
    await repository?.close();
  }

  /// 계정을 앱에서 빼고 이 계정의 메일과 로그인 정보를 기기에서 지운다.
  /// 서버의 메일은 그대로 둔다. 보던 계정을 빼면 남은 계정 가운데 첫 계정을 연다.
  Future<void> remove(String accountId) async {
    final auth = _auths[accountId];
    _accounts.removeWhere((a) => a.id == accountId);
    if (_active?.id == accountId) {
      _active = null;
      if (_accounts.isNotEmpty) await _open(_accounts.first);
    }
    notifyListeners();
    await _close(accountId);
    await auth?.signOut();
    await _storeFactory(accountId).delete();
    await db.deleteAccount(accountId);
    await preferences.forgetAccount(accountId);
    await db.deleteAccountData(accountId);
  }
}
