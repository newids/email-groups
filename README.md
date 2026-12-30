# email-groups

받은 이메일을 수신일 기준, 발신자 기준으로 묶어서 보는 Flutter 앱. 기획 내용은 [docs/PLAN.md](docs/PLAN.md)에 있다.

## 현재 상태

묶음 보기와 정리, 답장·전달, 여러 메일 계정, 데스크톱용 3단 배치가 들어 있다. Gmail과 Outlook 로그인은 가짜 응답으로, IMAP/SMTP는 시험용 서버로 확인했으며 실제 서비스 계정으로는 아직 확인하지 않았다. Gmail과 Outlook을 쓰려면 [docs/GMAIL_SETUP.md](docs/GMAIL_SETUP.md)와 [docs/ACCOUNTS.md](docs/ACCOUNTS.md)의 설정이 필요하다. 설정 없이도 샘플 메일 3,000통으로 화면을 볼 수 있다.

- 메일 계정: Gmail, iCloud, Outlook, 네이버, Daum, Yahoo와 직접 입력한 IMAP 서버를 여러 개 등록하고 사이드바에서 바꾼다. 휴대폰에서는 제목 줄의 계정 버튼을 쓴다.
- 날짜별 탭: 최근 7일은 하루씩, 그 이전은 월 단위로 묶는다. 하루 안에서는 같은 발신자의 메일을 한 줄로 접는다.
- 발신자별 탭: 발신자 주소별 묶음과 정렬(최근 수신순, 메일 많은 순, 안 읽은 메일 많은 순, 이름순), 발신자 상세 화면.
- 검색과 조건: 발신자 이름·주소와 제목 검색, 안 읽은 메일만, 첨부 있는 메일만, 기간, 분류. 두 탭에 함께 적용된다.
- 도메인으로 묶기: 발신자별 탭에서 같은 도메인의 발신자를 하나로 묶는다. gmail.com 같은 공용 메일 도메인은 주소별로 둔다.
- 메일 보기: HTML 본문을 표시하고 원격 이미지는 기본으로 막는다. 한 번 받은 본문은 기기에 보관한다. Gmail 계정이면 "Gmail에서 열기"를 제공한다.
- 메일 동작: 답장, 전체 답장, 전달, 읽음/읽지 않음, 보관, 삭제, 출력, 내보내기(.eml, .html, .txt). 상세 화면 위의 버튼, 마우스 오른쪽 버튼 메뉴, 길게 누르기로 실행한다.
- 묶음 정리: 날짜 묶음, 발신자 묶음을 읽음/읽지 않음으로 표시하거나 보관·삭제(휴지통 이동)한다. 묶음 제목의 ⋮ 버튼, 마우스 오른쪽 버튼, 길게 누르기로 연다. 발신자 상세 화면에서는 메일을 길게 눌러 여러 통을 고를 수 있다. 실행 뒤 6초 동안 실행 취소를 할 수 있고, 50통 이상이면 먼저 확인을 받는다.
- 넓은 화면(너비 900 이상): 왼쪽에 묶음 목록, 가운데에 고른 묶음의 메일, 오른쪽에 메일 내용을 두는 3단 배치로 바뀐다. 단축키는 `/` 검색, `Esc` 메일 닫기, `R` 답장, `A` 전체 답장, `F` 전달, `U` 읽음/읽지 않음, `E` 보관, `Delete` 삭제, `Ctrl+P`(Mac은 `⌘P`) 출력.
- 밀어서 정리(휴대폰 너비): 메일이나 발신자 묶음을 오른쪽으로 밀면 읽음/읽지 않음, 왼쪽으로 밀면 삭제(휴지통 이동)한다. 방향별 동작은 설정에서 바꾼다. 자세한 규칙은 [docs/MOBILE_SWIPE.md](docs/MOBILE_SWIPE.md)에 있다.
- AI: 묶음 메뉴의 "AI로 요약"과 답장 작성 화면의 "AI로 초안 쓰기". Claude API 키를 쓰거나, 설정에서 Ollama 같은 로컬 모델 서버로 바꾼다. Tailscale로 연결된 컴퓨터의 모델도 쓸 수 있다. 계정마다 동의한 뒤에만 메일 내용을 보낸다. 가짜 서버로만 확인했다. 설정 방법은 [docs/AI_AGENT.md](docs/AI_AGENT.md)에 있다.
- 일정용으로 복사: AI Copy to Calendar에 붙여 넣을 수 있게 제목, 보낸 사람, 받은 시각, 본문을 복사한다. 본문에서 선택한 부분만 복사할 수도 있다.
- 동기화: 앱을 열 때와 목록을 당겨서 새로고침할 때 바뀐 부분만 받는다.
- 설정 탭: 계정 추가와 빼기, 저장된 메일 수 확인, 다시 불러오기.

## 구조

```
lib/
  ai/                       AI 서비스와 로컬 모델 연결, 요청 문구
  accounts/                 메일 계정과 메일 서비스 목록
  auth/                     Google·Microsoft 로그인, 등록한 계정 관리
  data/
    mail_source.dart        메일 서비스별 구현이 따르는 인터페이스
    fake_mail_source.dart   샘플 데이터 소스
    gmail/                  Gmail API 호출, 응답 해석, Gmail 메일 소스
    imap/                   IMAP/SMTP 연결과 메일 소스
    database.dart           로컬 SQLite(drift) 스키마와 집계 쿼리
    mail_repository.dart    동기화와 조회
  domain/                   묶기 규칙, 날짜·시각 표기, 답장 작성, 내보내기
  settings/                 밀기 동작과 AI 설정
  ui/                       화면
```

## 실행

Flutter 3.50 이상이 필요하다.

```sh
flutter pub get
flutter run            # 연결된 기기 또는 에뮬레이터
flutter run -d linux   # Linux 데스크톱
flutter test
```

플랫폼별 빌드 방법과 배포 전에 할 일은 [docs/BUILD.md](docs/BUILD.md)에 정리했다. 아이폰에 설치하는 방법은 [docs/IOS_INSTALL.md](docs/IOS_INSTALL.md)에 있다.

`lib/data/database.dart`의 테이블을 바꾼 뒤에는 생성 코드를 다시 만든다.

```sh
dart run build_runner build
```
