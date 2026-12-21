# Gmail 연결 설정

앱이 Gmail에 접속하려면 Google Cloud에서 OAuth 클라이언트 ID를 발급받아 빌드할 때 넣어야 한다. 클라이언트 ID가 없는 빌드에서는 로그인 버튼이 비활성화되고 샘플 데이터만 쓸 수 있다.

## 1. Google Cloud 프로젝트

1. [Google Cloud Console](https://console.cloud.google.com/)에서 프로젝트를 만든다.
2. "API 및 서비스 > 라이브러리"에서 **Gmail API**를 사용 설정한다.
3. "API 및 서비스 > OAuth 동의 화면"을 만든다.
   - 사용자 유형: 외부
   - 게시 상태: 테스트
   - 테스트 사용자에 본인 Gmail 주소를 추가한다.
   - 범위(데이터 액세스)에 `https://www.googleapis.com/auth/gmail.modify`를 추가한다.

테스트 상태에서는 등록한 테스트 사용자만 로그인할 수 있고, 로그인이 7일마다 만료된다.

## 2. OAuth 클라이언트 ID

"API 및 서비스 > 사용자 인증 정보 > 사용자 인증 정보 만들기 > OAuth 클라이언트 ID"에서 세 개를 만든다.

| 유형 | 입력값 | 쓰이는 곳 |
|---|---|---|
| 웹 애플리케이션 | 이름만 입력 | Android 빌드의 `GOOGLE_SERVER_CLIENT_ID` |
| Android | 패키지 이름, SHA-1 인증서 지문 | 빌드에 넣지 않는다. 등록만 해 두면 된다 |
| iOS | 번들 ID | iOS 빌드의 `GOOGLE_IOS_CLIENT_ID` |

- 패키지 이름과 번들 ID는 현재 임시값 `com.example.emailGroups`(iOS), `com.example.email_groups`(Android)이다. 실제 ID를 정하면 `android/app/build.gradle.kts`의 `applicationId`와 Xcode의 Bundle Identifier를 먼저 바꾼다.
- 디버그 빌드의 SHA-1은 다음 명령으로 확인한다.

  ```sh
  keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android
  ```

## 3. iOS 추가 설정

`ios/Runner/Info.plist`에 iOS 클라이언트 ID를 뒤집은 값을 URL 스킴으로 등록한다. 클라이언트 ID가 `1234-abcd.apps.googleusercontent.com`이면 다음과 같다.

```xml
<key>CFBundleURLTypes</key>
<array>
  <dict>
    <key>CFBundleTypeRole</key>
    <string>Editor</string>
    <key>CFBundleURLSchemes</key>
    <array>
      <string>com.googleusercontent.apps.1234-abcd</string>
    </array>
  </dict>
</array>
```

## 4. 실행

```sh
# Android
flutter run --dart-define=GOOGLE_SERVER_CLIENT_ID=<웹 클라이언트 ID>

# iOS
flutter run --dart-define=GOOGLE_IOS_CLIENT_ID=<iOS 클라이언트 ID>
```

클라이언트 ID는 비밀 값이 아니지만, 저장소에 넣지 않고 빌드 인자로 전달한다.

## 동작 방식

- 요청하는 권한은 `gmail.modify` 하나다. 메일 읽기와 라벨 변경(읽음 처리, 보관, 휴지통 이동)에 쓰고, 영구 삭제는 할 수 없는 권한이다.
- 첫 동기화는 받은편지함의 최근 1년 메일을 최신순으로 100통씩 받는다. 받는 대로 화면에 나타난다.
- 이후에는 앱을 열 때와 목록을 당겨서 새로고침할 때 바뀐 부분만 받는다.
- 로그아웃하면 기기에 저장한 메일 목록을 지운다.

## 실제 계정으로 확인할 항목

Gmail 연동 코드는 가짜 HTTP 응답으로만 시험했다. 실제 계정으로 처음 실행할 때 다음을 확인해야 한다.

- 로그인과 권한 동의 화면이 뜨고, 앱을 다시 켰을 때 로그인이 유지되는지
- 한글 발신자 이름과 제목이 깨지지 않는지
- 메일이 많은 계정에서 첫 동기화가 할당량 오류 없이 끝나는지
- Gmail 웹에서 메일을 읽거나 지운 뒤 새로고침하면 반영되는지
- 앱에서 읽음 처리·보관·삭제한 결과가 Gmail 웹과 일치하는지, 실행 취소하면 원래대로 돌아오는지. 처음에는 지워져도 괜찮은 메일 몇 통으로 확인한다.
