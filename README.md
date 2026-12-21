# email-groups

받은 이메일을 수신일 기준, 발신자 기준으로 묶어서 보는 Flutter 앱. 기획 내용은 [docs/PLAN.md](docs/PLAN.md)에 있다.

## 현재 상태

0단계(뼈대)까지 구현되어 있다. 실제 메일 계정에는 아직 연결하지 않고, 앱 안에서 만든 샘플 메일 3,000통으로 동작한다.

- 날짜별 탭: 최근 7일은 하루씩, 그 이전은 월 단위로 묶는다. 하루 안에서는 같은 발신자의 메일을 한 줄로 접는다.
- 발신자별 탭: 발신자 주소별 묶음과 정렬(최근 수신순, 메일 많은 순, 안 읽은 메일 많은 순, 이름순), 발신자 상세 화면.
- 설정 탭: 저장된 메일 수 확인, 샘플 데이터 다시 불러오기.

## 구조

```
lib/
  data/
    mail_source.dart        메일 서비스별 구현이 따르는 인터페이스
    fake_mail_source.dart   샘플 데이터 소스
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
