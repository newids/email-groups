# 아이폰용 앱 빌드와 설치 방법

이 앱을 빌드해 아이폰에 설치하는 방법을 정리한 문서다. 다른 플랫폼은 [BUILD.md](BUILD.md)에 있다.

서명 없는 릴리스 빌드는 GitHub Actions(`.github/workflows/ios.yml`)에서 확인한다. 서명, 실제 아이폰 설치, TestFlight 업로드는 해 보지 못했고 Flutter와 Apple의 표준 절차를 이 프로젝트에 맞춰 적었다.

## 설치 방법 고르기

아이폰은 서명된 앱만 설치할 수 있다. Windows나 macOS처럼 파일 하나를 내려받아 바로 설치하는 방법은 없다.

| 방법 | 필요한 계정 | 설치할 수 있는 사람 | 사용 기간 |
| --- | --- | --- | --- |
| A. Mac에 연결해 직접 설치 | 무료 Apple 계정 | 본인 아이폰 | 7일. 지나면 다시 설치 |
| A. Mac에 연결해 직접 설치 | Apple Developer Program(유료) | 본인 아이폰 | 1년 |
| B. TestFlight | Apple Developer Program(유료) | 초대받은 사람 | 빌드마다 90일 |
| C. App Store | Apple Developer Program(유료) | 누구나 | 제한 없음 |

혼자 써 보는 단계라면 A, 다른 사람에게 시험용으로 나눠 줄 때는 B를 쓴다.

## 준비

### 필요한 것

- Mac과 Xcode. Xcode를 설치한 뒤 한 번 실행해 iOS 구성 요소까지 설치한다.
- Flutter 3.50 이상. `flutter doctor`에서 Xcode 항목에 문제가 없어야 한다.
- iOS 15 이상인 아이폰과 연결 케이블
- Apple 계정

### 저장소 받기

```sh
git clone https://github.com/newids/email-groups.git
cd email-groups
flutter pub get
```

### 번들 ID 확인하기

번들 ID는 `io.github.newids.emailgroups`이다. 번들 ID는 전 세계에서 한 팀만 등록할 수 있다. 이 앱의 배포자와 다른 Apple 계정으로 서명할 때는 자기만의 값(예: `com.내도메인.emailgroups`)으로 바꾼다. 같은 값을 무료 계정(Personal Team)으로 먼저 등록하면 나중에 유료 계정으로 등록하지 못할 수 있으므로, 유료 계정으로 배포할 계획이면 무료 계정으로 시험할 때도 다른 값을 쓴다.

1. `open ios/Runner.xcworkspace`로 Xcode를 연다.
2. 왼쪽 목록에서 Runner 프로젝트를 누르고, TARGETS의 Runner를 고른다.
3. Signing & Capabilities 탭에서 Bundle Identifier를 바꾼다.

### 서명 팀 고르기

1. Xcode의 Settings > Accounts에서 Apple 계정을 추가한다.
2. 같은 Signing & Capabilities 탭에서 "Automatically manage signing"을 켜고 Team을 고른다. 무료 계정은 "Personal Team"으로 보인다.

### Google 로그인 설정

샘플 데이터만 볼 때는 건너뛰어도 된다. 로그인하려면 다음을 한다.

1. Google Cloud에서 iOS 유형의 OAuth 클라이언트를 만든다. 위에서 정한 번들 ID를 넣는다. 자세한 절차는 [GMAIL_SETUP.md](GMAIL_SETUP.md)에 있다.
2. 클라이언트 ID를 뒤집은 값을 URL 스킴 파일에 적는다.

```sh
cp ios/Flutter/GoogleAuth.xcconfig.example ios/Flutter/GoogleAuth.xcconfig
# GoogleAuth.xcconfig를 열어 값을 자기 클라이언트 ID에 맞게 바꾼다
```

3. 아래의 모든 실행·빌드 명령에 `--dart-define=GOOGLE_IOS_CLIENT_ID=<iOS 클라이언트 ID>`를 붙인다.

## A. Mac에 연결해 직접 설치

### 아이폰 쪽 준비

1. 아이폰을 Mac에 케이블로 연결하고, "이 컴퓨터를 신뢰하겠습니까?"에서 신뢰를 누른다.
2. iOS 16 이상이면 설정 > 개인정보 보호 및 보안 > 개발자 모드를 켜고 다시 시작한다. 이 메뉴는 Xcode가 실행된 Mac에 연결한 뒤에 나타난다.

### 설치

```sh
# 연결된 아이폰의 기기 ID 확인
flutter devices

# 빌드해서 설치하고 실행
flutter run --release -d <기기 ID> \
  --dart-define=GOOGLE_IOS_CLIENT_ID=<iOS 클라이언트 ID>
```

설치가 끝나면 터미널에서 `q`를 눌러 끝내도 앱은 아이폰에 남는다. `--release`를 빼면 디버그 빌드가 설치되는데, 디버그 빌드는 케이블을 뺀 뒤 홈 화면에서 열면 실행되지 않는다.

### 처음 실행할 때

"신뢰하지 않는 개발자"라는 안내가 뜨면 설정 > 일반 > VPN 및 기기 관리에서 자기 Apple 계정을 누르고 신뢰한다. 이때 아이폰이 인터넷에 연결되어 있어야 한다.

### 무료 계정의 제한

- 설치하고 7일이 지나면 앱이 열리지 않는다. 같은 명령으로 다시 설치하면 된다. 앱을 지우지 않고 덮어 설치하면 데이터는 남는다.
- 한 아이폰에 이런 방식으로 설치할 수 있는 앱은 3개까지다.

## B. TestFlight로 나눠 주기

1. [App Store Connect](https://appstoreconnect.apple.com)의 앱 메뉴에서 새 앱을 만든다. 번들 ID는 Xcode에 적은 값을 고른다.
2. 업로드할 파일을 만든다.

```sh
flutter build ipa --release \
  --dart-define=GOOGLE_IOS_CLIENT_ID=<iOS 클라이언트 ID>
```

3. `build/ios/ipa/`에 생긴 `.ipa` 파일을 Mac App Store의 Transporter 앱에 끌어 놓고 전송한다.
4. App Store Connect의 TestFlight 탭에서 처리가 끝난 빌드를 고르고 시험할 사람을 초대한다. 내부 테스터(App Store Connect 사용자)는 바로 받을 수 있고, 외부 테스터는 첫 빌드가 Apple의 베타 심사를 거친 뒤에 받을 수 있다.
5. 초대받은 사람은 아이폰에 TestFlight 앱을 설치하고 초대 링크를 열어 앱을 설치한다.

다시 올릴 때는 `pubspec.yaml`의 `version`에서 `+` 뒤의 빌드 번호를 올려야 한다. 같은 번호는 업로드가 거절된다.

Google Cloud의 OAuth 동의 화면이 "테스트" 상태이면, 시험할 사람의 Gmail 주소를 테스트 사용자로 등록해야 로그인할 수 있다.

## C. App Store 배포

파일을 만들고 올리는 방법은 B와 같다. 그 뒤 App Store Connect에서 설명, 화면 캡처, 개인정보 처리 내용을 채우고 심사를 신청한다. 이 앱은 Gmail 권한을 쓰므로, 공개 전에 Google의 OAuth 심사도 받아야 한다. 심사 조건은 [PLAN.md](PLAN.md)에 있다.

## 시뮬레이터에서 실행

아이폰과 서명 없이 화면만 볼 때 쓴다.

```sh
open -a Simulator
flutter run -d iphone
```

## 문제가 생겼을 때

| 증상 | 확인할 것 |
| --- | --- |
| `Failed to register bundle identifier` | 다른 사람이 쓰는 번들 ID다. 다른 값으로 바꾼다 |
| `Signing for "Runner" requires a development team` | Xcode에서 Team을 골랐는지 확인한다 |
| `flutter devices`에 아이폰이 없음 | 잠금을 풀었는지, 컴퓨터를 신뢰했는지, 개발자 모드를 켰는지 확인한다 |
| 앱이 설치됐는데 열리지 않음 | 개발자를 신뢰했는지, 무료 계정이면 7일이 지났는지, `--release`로 설치했는지 확인한다 |
| 로그인 버튼이 꺼져 있음 | `GOOGLE_IOS_CLIENT_ID`를 넘겨 빌드했는지 확인한다 |
| 로그인할 때 앱이 종료되거나 앱으로 돌아오지 않음 | `GoogleAuth.xcconfig`의 값이 클라이언트 ID를 뒤집은 값과 같은지 확인한다 |
