import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/database.dart';
import '../data/fake_mail_source.dart';
import '../data/gmail/gmail_api.dart';
import '../data/gmail/gmail_source.dart';
import '../data/mail_repository.dart';
import 'auth_provider.dart';

/// 어느 계정으로 앱을 쓰고 있는지 관리한다.
/// 계정이 정해지면 [repository]가 채워진다.
class SessionController extends ChangeNotifier {
  SessionController({required this.db, AuthProvider? auth})
    : auth = auth ?? createAuthProvider();

  /// 시험처럼 저장소를 미리 정해 두고 시작할 때 쓴다.
  SessionController.withRepository(MailRepository repository)
    : db = repository.db,
      auth = createAuthProvider(),
      _repository = repository,
      _restoring = false;

  final AppDatabase db;
  final AuthProvider auth;

  MailRepository? _repository;
  bool _restoring = true;
  http.Client? _httpClient;

  MailRepository? get repository => _repository;

  /// 앱을 켠 직후 이전 로그인을 복원하는 중인지.
  bool get restoring => _restoring;

  bool get isSampleAccount => _repository?.source is FakeMailSource;

  /// 이전에 로그인한 Google 계정이 있으면 그 계정으로 시작한다.
  Future<void> restore() async {
    final email = await auth.restore();
    if (email != null) _useGmail(email);
    _restoring = false;
    notifyListeners();
  }

  /// Google 로그인 화면을 띄운다. 로그인했으면 true.
  Future<bool> signInWithGoogle() async {
    final email = await auth.signIn();
    if (email == null) return false;
    _useGmail(email);
    notifyListeners();
    return true;
  }

  /// 로그인 없이 샘플 데이터로 시작한다.
  void useSampleData() {
    _repository = MailRepository(db: db, source: FakeMailSource());
    notifyListeners();
  }

  /// 로그아웃하고 이 계정의 메일을 기기에서 지운다.
  Future<void> signOut() async {
    final repository = _repository;
    if (repository == null) return;
    _repository = null;
    notifyListeners();
    if (repository.source is GmailSource) await auth.signOut();
    await db.deleteAccountData(repository.accountId);
    _httpClient?.close();
    _httpClient = null;
  }

  void _useGmail(String email) {
    final client = _httpClient ??= http.Client();
    _repository = MailRepository(
      db: db,
      source: GmailSource(
        api: GmailApi(client: client, accessToken: auth.accessToken),
        email: email,
      ),
    );
  }
}
