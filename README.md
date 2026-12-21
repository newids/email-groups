# email-groups

받은 이메일을 수신일 기준, 발신자 기준으로 묶어서 보는 Flutter 앱. 기획 내용은 [docs/PLAN.md](docs/PLAN.md)에 있다.

## 현재 상태

2단계(읽기와 탐색)까지의 코드가 들어 있다. Gmail 연동은 가짜 HTTP 응답으로만 시험했고 실제 계정으로는 아직 확인하지 않았다. 실제 계정으로 쓰려면 [docs/GMAIL_SETUP.md](docs/GMAIL_SETUP.md)의 설정이 필요하다. 설정 없이도 샘플 메일 3,000통으로 화면을 볼 수 있다.

- 로그인 화면: Google 계정으로 로그인(Android, iOS) 또는 샘플 데이터로 둘러보기.
- 날짜별 탭: 최근 7일은 하루씩, 그 이전은 월 단위로 묶는다. 하루 안에서는 같은 발신자의 메일을 한 줄로 접는다.
- 발신자별 탭: 발신자 주소별 묶음과 정렬(최근 수신순, 메일 많은 순, 안 읽은 메일 많은 순, 이름순), 발신자 상세 화면.
- 검색과 조건: 발신자 이름·주소와 제목 검색, 안 읽은 메일만, 첨부 있는 메일만, 기간, 분류. 두 탭에 함께 적용된다.
- 도메인으로 묶기: 발신자별 탭에서 같은 도메인의 발신자를 하나로 묶는다. gmail.com 같은 공용 메일 도메인은 주소별로 둔다.
- 메일 보기: HTML 본문을 표시하고 원격 이미지는 기본으로 막는다. 한 번 받은 본문은 기기에 보관한다. Gmail 계정이면 "Gmail에서 열기"를 제공한다.
- 동기화: 앱을 열 때와 목록을 당겨서 새로고침할 때 바뀐 부분만 받는다.
- 설정 탭: 저장된 메일 수 확인, 다시 불러오기, 로그아웃.

## 구조

```
lib/
  auth/                     Google 로그인, 사용 중인 계정 관리
  data/
    mail_source.dart        메일 서비스별 구현이 따르는 인터페이스
    fake_mail_source.dart   샘플 데이터 소스
    gmail/                  Gmail API 호출, 응답 해석, Gmail 메일 소스
    database.dart           로컬 SQLite(drift) 스키마와 집계 쿼리
    mail_repository.dart    동기화와 조회
  domain/                   묶기 규칙, 날짜·시각 표기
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

`lib/data/database.dart`의 테이블을 바꾼 뒤에는 생성 코드를 다시 만든다.

```sh
dart run build_runner build
```
