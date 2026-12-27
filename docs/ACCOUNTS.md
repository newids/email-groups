# 메일 계정 연결

앱에서 연결할 수 있는 메일 서비스와 준비할 것을 정리한다. 계정은 왼쪽 사이드바의 `+` 버튼이나 설정 탭의 "계정 추가"로 등록한다.

## 지원하는 서비스

| 서비스 | 연결 방식 | 데스크톱 | 휴대폰 | 준비할 것 |
|---|---|---|---|---|
| Gmail | Google 로그인, Gmail API | O | O (한 계정) | 빌드에 클라이언트 ID([GMAIL_SETUP.md](GMAIL_SETUP.md)) |
| Outlook, Microsoft 365 | Microsoft 로그인, IMAP/SMTP | O | X | 빌드에 클라이언트 ID(아래) |
| iCloud 메일 | IMAP/SMTP | O | O | Apple 계정에서 만든 앱 암호 |
| 네이버 메일 | IMAP/SMTP | O | O | IMAP 사용 설정, 애플리케이션 비밀번호 |
| Daum 메일 | IMAP/SMTP | O | O | IMAP 사용 설정, 앱 비밀번호 |
| Yahoo 메일 | IMAP/SMTP | O | O | 앱 비밀번호 |
| 그 밖의 메일 | IMAP/SMTP 직접 입력 | O | O | 서버 주소, 포트, 비밀번호 |

실제 서비스 계정으로는 아직 확인하지 않았다. IMAP/SMTP 코드는 시험용 서버(Dovecot)로 확인했다.

POP3는 지원하지 않는다. 읽음 상태와 보관함을 서버와 맞출 수 없기 때문이다. Exchange 전용 방식(EWS, ActiveSync)도 지원하지 않는다.

## 서버 주소

| 서비스 | 받기(IMAP) | 보내기(SMTP) | 확인한 곳 |
|---|---|---|---|
| iCloud | `imap.mail.me.com` 993 TLS | `smtp.mail.me.com` 587 STARTTLS | [Apple 지원](https://support.apple.com/102525) |
| Outlook.com | `outlook.office365.com` 993 TLS | `smtp-mail.outlook.com` 587 STARTTLS | [Microsoft 지원](https://support.microsoft.com/office/d088b986-291d-42b8-9564-9c414e2aa040) |
| Microsoft 365 | `outlook.office365.com` 993 TLS | `smtp.office365.com` 587 STARTTLS | 공식 문서 확인 필요 |
| 네이버 | `imap.naver.com` 993 TLS | `smtp.naver.com` 465 TLS | 공식 문서 확인 필요 |
| Daum | `imap.daum.net` 993 TLS | `smtp.daum.net` 465 TLS | [Daum 고객센터](https://cs.daum.net/faq/service/43/category/9234/detail/30863) |
| Yahoo | `imap.mail.yahoo.com` 993 TLS | `smtp.mail.yahoo.com` 465 TLS | 공식 문서 확인 필요 |

"확인한 곳"이 있는 값은 그 페이지를 인용한 검색 결과로 대조했다. 직접 입력할 때는 TLS와 STARTTLS만 고를 수 있고, 암호화하지 않는 연결은 막아 두었다.

## Outlook 클라이언트 ID

1. [Microsoft Entra 관리 센터](https://entra.microsoft.com)에서 앱을 등록한다. 지원 계정 유형은 "모든 조직 디렉터리의 계정 및 개인 Microsoft 계정"을 고른다.
2. 인증 메뉴에서 "모바일 및 데스크톱 애플리케이션" 플랫폼을 추가하고 리디렉션 URI에 `http://localhost`를 넣는다.
3. 앱이 요청하는 권한은 `IMAP.AccessAsUser.All`, `SMTP.Send`, `offline_access`, `openid`, `email`, `profile`이다.
4. 빌드할 때 애플리케이션(클라이언트) ID를 넘긴다. 보안 비밀은 필요 없다.

```sh
flutter run -d linux --dart-define=MICROSOFT_CLIENT_ID=<애플리케이션 ID>
```

회사나 학교 계정은 관리자가 앱 사용을 승인해야 하거나 IMAP/SMTP가 꺼져 있을 수 있다. GitHub Actions에서 만드는 설치 파일에는 저장소 Secrets의 `MICROSOFT_CLIENT_ID` 값이 들어간다.

## 비밀번호 보관

- 비밀번호와 로그인 토큰은 계정별로 기기의 보안 저장소(iOS·macOS 키체인, Android Keystore, Windows 자격 증명)에 둔다. Linux에서는 앱 데이터 폴더에 본인만 읽을 수 있는 파일로 둔다.
- 계정을 빼면 비밀번호, 토큰, 저장한 메일을 이 기기에서 지운다. 서버의 메일은 그대로 남는다.

## 서비스 추가하기

비밀번호로 연결하는 IMAP 서비스는 `lib/accounts/mail_providers.dart`의 목록에 항목을 더하면 화면에 나타난다. IMAP이 아닌 방식은 `MailSource`를 구현하고 `SessionController`에서 그 구현을 만들도록 연결한다.

## 시험용 서버로 확인하기

`test/imap_live_test.dart`는 실제 IMAP/SMTP 서버에 접속하는 시험이며, 환경 변수가 없으면 건너뛴다. 127.0.0.1에서 비밀번호 `secret`으로 아무 아이디나 받는 서버를 띄운 뒤 실행한다.

```sh
MAIL_TEST_IMAP_PORT=11143 MAIL_TEST_SMTP_PORT=11025 flutter test test/imap_live_test.dart
```
