# 플랫폼별 빌드 방법

Android, iOS, Linux, macOS, Windows에서 이 앱을 빌드하는 방법을 정리한 문서다. Google 로그인에 쓰는 클라이언트 ID를 발급받는 절차는 [GMAIL_SETUP.md](GMAIL_SETUP.md)에 있다.

이 문서의 명령 가운데 실제로 실행해 확인한 것은 Linux 디버그 빌드, GitHub Actions에서 돌린 Windows·macOS 릴리스 빌드와 설치 파일 생성, Android 릴리스 빌드, iOS 서명 없는 빌드, 그리고 `flutter analyze`와 `flutter test`다. 휴대폰에 설치해 실행하는 것과 스토어에 올리는 것은 해 보지 못했고, Flutter의 표준 절차를 이 프로젝트에 맞춰 적었다.

## 현재 준비 상태

| 플랫폼 | 프로젝트 폴더 | 빌드할 수 있는 컴퓨터 | 상태 |
| --- | --- | --- | --- |
| Android | `android/` | Linux, macOS, Windows | GitHub Actions에서 릴리스 APK와 App Bundle 빌드 확인, 설치와 실행은 미확인 |
| iOS | `ios/` | macOS | GitHub Actions에서 서명 없는 릴리스 빌드 확인, 서명과 설치는 미확인 |
| Linux | `linux/` | Linux | 디버그 빌드와 실행 확인 |
| macOS | `macos/` | macOS | GitHub Actions에서 릴리스 빌드, 10초 실행, DMG 생성 확인. 화면 동작은 미확인 |
| Windows | `windows/` | Windows | GitHub Actions에서 릴리스 빌드와 설치 파일 생성 확인, 실행은 미확인 |

## 공통 준비

- Flutter 3.50 이상(Dart 3.14 이상)을 설치한다. `flutter doctor`로 플랫폼별 도구가 갖춰졌는지 볼 수 있다.
- 저장소를 받은 뒤 한 번 실행한다.

```sh
flutter pub get
flutter analyze
flutter test
```

- `lib/data/database.dart`의 테이블을 바꾼 경우에만 생성 코드를 다시 만든다. 생성된 파일은 저장소에 들어 있으므로 평소에는 필요 없다.

```sh
dart run build_runner build
```

### 클라이언트 ID 전달

클라이언트 ID는 저장소에 넣지 않고 빌드 명령의 `--dart-define`으로 넘긴다. `flutter run`과 `flutter build` 모두 같은 방식이다. 값을 넘기지 않고 빌드하면 Gmail과 Outlook 항목이 꺼지고, IMAP 계정과 샘플 데이터는 쓸 수 있다. Outlook용 `MICROSOFT_CLIENT_ID`는 [ACCOUNTS.md](ACCOUNTS.md)를 참고한다.

| 플랫폼 | 넘길 값 |
| --- | --- |
| Android | `GOOGLE_SERVER_CLIENT_ID` (웹 애플리케이션 클라이언트 ID) |
| iOS | `GOOGLE_IOS_CLIENT_ID` |
| Linux, macOS, Windows | `GOOGLE_DESKTOP_CLIENT_ID`, `GOOGLE_DESKTOP_CLIENT_SECRET` |

명령이 길어지면 값을 JSON 파일에 적고 `--dart-define-from-file=<파일>`로 넘길 수 있다. 이 파일은 저장소에 올리지 않는다.

### 패키지 ID

모든 플랫폼에서 `io.github.newids.emailgroups`를 쓴다. 스토어에 올린 뒤에는 바꿀 수 없다. Google Cloud의 OAuth 클라이언트도 이 값으로 만든다. Windows는 패키지 ID를 쓰지 않는다.

| 플랫폼 | 적힌 곳 |
| --- | --- |
| Android | `android/app/build.gradle.kts`의 `namespace`, `applicationId`와 `MainActivity.kt`의 패키지 이름 |
| iOS | Xcode의 Runner 대상 > Bundle Identifier |
| macOS | `macos/Runner/Configs/AppInfo.xcconfig`의 `PRODUCT_BUNDLE_IDENTIFIER` |
| Linux | `linux/CMakeLists.txt`의 `APPLICATION_ID` |

Linux와 macOS는 이 값으로 앱 데이터 폴더를 정하고, Windows는 `windows/runner/Runner.rc`의 회사 이름(`newids`)과 제품 이름으로 정한다. 값을 바꾸면 이전에 저장한 계정과 메일을 읽지 못한다.

### 앱 이름

홈 화면과 앱 목록에 보이는 이름은 모든 플랫폼에서 "메일 묶어보기"다. Android는 `android/app/src/main/AndroidManifest.xml`의 `android:label`, iOS는 `ios/Runner/Info.plist`의 `CFBundleDisplayName`과 `CFBundleName`에 적는다. 데스크톱은 [데스크톱 창 설정](#데스크톱-창-설정)에 있다.

### 버전

`pubspec.yaml`의 `version: 0.1.0+1`에서 `+` 앞이 표시되는 버전, 뒤가 빌드 번호다. 스토어에 올릴 때마다 빌드 번호를 올린다.

### GitHub 릴리스

1. `pubspec.yaml`의 버전을 올려 푸시한다.
2. GitHub에서 `v<버전>` 이름으로 릴리스 초안을 만들고, 같은 이름의 태그를 푸시한다.
3. Windows와 macOS 워크플로가 빌드한 설치 파일을 그 릴리스에 올린다. 릴리스가 먼저 있어야 올릴 수 있다.
4. 파일을 확인하고 초안을 공개한다.

## Android

### 필요한 것

- Android Studio 또는 Android SDK 명령줄 도구, JDK 17
- `flutter doctor --android-licenses`로 SDK 사용권 동의

### 실행과 빌드

```sh
# 연결된 기기나 에뮬레이터에서 실행
flutter run --dart-define=GOOGLE_SERVER_CLIENT_ID=<웹 클라이언트 ID>

# 직접 설치할 APK
flutter build apk --release --dart-define=GOOGLE_SERVER_CLIENT_ID=<웹 클라이언트 ID>

# Play 스토어에 올릴 App Bundle
flutter build appbundle --release --dart-define=GOOGLE_SERVER_CLIENT_ID=<웹 클라이언트 ID>
```

결과물 위치:

- APK: `build/app/outputs/flutter-apk/app-release.apk`
- App Bundle: `build/app/outputs/bundle/release/app-release.aab`

### 서명

릴리스 빌드는 `android/key.properties`가 있으면 거기 적힌 키로 서명하고, 없으면 디버그 키로 서명하면서 경고를 낸다(`android/app/build.gradle.kts`). 디버그 키로 서명한 파일은 Play 스토어에 올릴 수 없다. 두 경우 모두 GitHub Actions 빌드에서 확인했다.

키를 준비하는 순서는 다음과 같다.

1. 업로드 키를 만든다. 비밀번호를 묻는 대로 입력한다. 키 파일은 `android/` 폴더에 두거나 저장소 밖에 둔다.

```sh
keytool -genkey -v -keystore android/upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

2. `android/key.properties.example`을 `android/key.properties`로 복사하고 값을 채운다.

| 항목 | 내용 |
| --- | --- |
| `storeFile` | 키 파일 위치. `android/` 폴더 기준 경로 또는 절대 경로 |
| `storePassword` | 키 저장소 비밀번호 |
| `keyAlias` | 키를 만들 때 준 별칭(위 명령에서는 `upload`) |
| `keyPassword` | 키 비밀번호. 따로 정하지 않았으면 저장소 비밀번호와 같다 |

3. `flutter build appbundle --release ...`로 빌드한다. 경고가 나오지 않으면 업로드 키로 서명된 것이다.

`key.properties`와 키 파일(`*.jks`, `*.keystore`)은 `android/.gitignore`에 들어 있어 저장소에 올라가지 않는다. 키 파일과 비밀번호를 잃어버리면 같은 키로 다시 서명할 수 없으므로 따로 안전한 곳에 보관한다. Play 앱 서명을 쓰면 업로드 키는 Google에 요청해 바꿀 수 있다.

Google 로그인은 서명 키의 SHA-1 지문으로 앱을 확인한다. 디버그 키, 업로드 키, Play 앱 서명 키의 지문이 서로 다르므로, 쓰는 키마다 Google Cloud에 Android 클라이언트를 등록해야 한다.

- 디버그 키와 업로드 키의 지문: `cd android && ./gradlew signingReport`
- Play 앱 서명 키의 지문: Play Console의 앱 서명 화면

### GitHub Actions에서 빌드하기

`.github/workflows/android.yml`이 PR(문서만 바뀐 경우는 제외)과 수동 실행에서 돈다. 릴리스 APK를 빌드해 앱 이름, 패키지 ID, 권한을 확인하고, 실행 중에만 쓰는 키로 App Bundle을 만들어 `key.properties` 서명이 적용되는지 본다.

실행 화면의 Artifacts에서 `android-apk`를 내려받아 압축을 풀면 `app-release.apk`가 나온다. Android 7.0 이상에서 설치할 수 있다.

- 실행할 때마다 다른 디버그 키로 서명하므로 이전 APK 위에 덮어 설치되지 않는다. 먼저 설치한 앱을 지우면 저장된 계정과 메일도 지워진다.
- 같은 이유로 이 APK에서는 Google 로그인이 되지 않는다. Google은 서명 키의 지문으로 앱을 확인하는데 지문이 매번 달라진다. Google 로그인은 자기 컴퓨터에서 빌드해 확인한다.
- 릴리스에는 올리지 않는다.

## iOS

아이폰에 설치하는 방법까지 포함한 자세한 절차는 [IOS_INSTALL.md](IOS_INSTALL.md)에 있다. 여기에는 명령만 간단히 적는다.

### 필요한 것

- macOS, Xcode, CocoaPods
- 실제 기기에서 실행하거나 배포하려면 Apple 개발자 계정

### 빌드 전 설정

- `ios/Flutter/GoogleAuth.xcconfig.example`을 `ios/Flutter/GoogleAuth.xcconfig`로 복사하고 iOS 클라이언트 ID를 뒤집은 값을 적는다. Google 로그인 뒤 앱으로 돌아오는 URL 스킴으로 쓰인다. 자세한 내용은 [GMAIL_SETUP.md](GMAIL_SETUP.md)의 "iOS 추가 설정"에 있다.
- `ios/Runner.xcworkspace`를 Xcode로 열고 Runner 대상의 Signing & Capabilities에서 팀을 고른다.

### 실행과 빌드

```sh
# 시뮬레이터나 연결된 기기에서 실행
flutter run --dart-define=GOOGLE_IOS_CLIENT_ID=<iOS 클라이언트 ID>

# App Store에 올릴 파일
flutter build ipa --release --dart-define=GOOGLE_IOS_CLIENT_ID=<iOS 클라이언트 ID>
```

결과물은 `build/ios/ipa/` 아래에 생긴다. Xcode의 Organizer나 Transporter 앱으로 App Store Connect에 올린다.

## Linux

### 필요한 것

Ubuntu 기준 패키지는 다음과 같다.

```sh
sudo apt-get install clang cmake ninja-build pkg-config \
  libgtk-3-dev libsecret-1-dev libjsoncpp-dev libsqlite3-dev
```

`libsecret-1-dev`와 `libjsoncpp-dev`는 보안 저장소 플러그인을 빌드하는 데 필요하다. Linux에서는 이 플러그인을 실제로 쓰지 않고 토큰을 파일에 보관하지만, 플러그인이 함께 빌드되므로 빠지면 빌드가 실패한다.

### 실행과 빌드

```sh
# 실행
flutter run -d linux \
  --dart-define=GOOGLE_DESKTOP_CLIENT_ID=<데스크톱 클라이언트 ID> \
  --dart-define=GOOGLE_DESKTOP_CLIENT_SECRET=<데스크톱 클라이언트 보안 비밀>

# 릴리스 빌드
flutter build linux --release \
  --dart-define=GOOGLE_DESKTOP_CLIENT_ID=<데스크톱 클라이언트 ID> \
  --dart-define=GOOGLE_DESKTOP_CLIENT_SECRET=<데스크톱 클라이언트 보안 비밀>
```

결과물은 `build/linux/x64/release/bundle/` 폴더다(ARM 컴퓨터에서는 `x64` 대신 `arm64`). 실행 파일 `email_groups`와 `lib/`, `data/` 폴더가 함께 있어야 하므로 폴더째로 옮긴다. 받는 쪽 컴퓨터에는 GTK 3, libsecret, jsoncpp 실행 라이브러리가 있어야 한다.

배포용 묶음(deb, AppImage, Flatpak 등)은 아직 정하지 않았다.

## macOS

### 필요한 것

- macOS, Xcode, CocoaPods

### 적용해 둔 설정

macOS 앱은 기본적으로 샌드박스에서 실행되어 네트워크를 쓸 수 없다. `macos/Runner/DebugProfile.entitlements`와 `macos/Runner/Release.entitlements`에 `com.apple.security.network.client`와 `com.apple.security.network.server`를 추가해 두었다.

`network.client`는 Gmail 서버에 접속하는 데, `network.server`는 로그인 결과를 로컬 주소로 받는 데 필요하다.

같은 두 파일에 Keychain Sharing 권한(`keychain-access-groups`, 빈 목록)도 추가해 두었다. 보안 저장소 플러그인이 키체인에 로그인 토큰을 보관하는 데 필요하다고 안내하는 설정이다. 다른 앱과 키체인 항목을 나눠 쓰지 않으므로 그룹 이름은 넣지 않았다.

이 권한에는 다음 제약이 따른다.

- 프로비저닝 프로필이 있어야 하므로 Xcode에서 서명 팀을 골라야 빌드한 앱이 실행된다.
- 무료 Apple 계정으로 서명하면 빌드한 Mac에서만 실행된다. 다른 Mac에 나눠 주려면 유료 Apple Developer Program 계정이 필요하다.

이 제약을 피하려면 두 파일에서 `keychain-access-groups`를 빼고, `lib/auth/token_store.dart`의 `SecureTokenStore`가 macOS에서 `MacOsOptions(usesDataProtectionKeychain: false)`를 쓰도록 바꾸면 된다. 이 경우 예전 방식의 키체인에 보관하며 프로비저닝 프로필이 필요 없다. 지금은 적용하지 않았다.

### 빌드 전에 할 일

- `macos/Runner.xcworkspace`를 Xcode로 열고 Runner 대상의 Signing & Capabilities에서 팀을 고른다.

### 실행과 빌드

```sh
flutter run -d macos \
  --dart-define=GOOGLE_DESKTOP_CLIENT_ID=<데스크톱 클라이언트 ID> \
  --dart-define=GOOGLE_DESKTOP_CLIENT_SECRET=<데스크톱 클라이언트 보안 비밀>

flutter build macos --release \
  --dart-define=GOOGLE_DESKTOP_CLIENT_ID=<데스크톱 클라이언트 ID> \
  --dart-define=GOOGLE_DESKTOP_CLIENT_SECRET=<데스크톱 클라이언트 보안 비밀>
```

결과물은 `build/macos/Build/Products/Release/email_groups.app`이다. Intel과 Apple Silicon에서 모두 실행되는 유니버설 앱으로 만들어진다.

### 서명 팀 없이 빌드하기

Xcode에서 서명 팀을 고르지 않으면 앱은 임시 서명(ad-hoc)으로 만들어진다. 이때 Keychain Sharing 권한이 남아 있으면 앱이 실행되지 않으므로, 권한을 빼고 예전 방식의 키체인을 쓰도록 빌드한다.

```sh
for f in macos/Runner/DebugProfile.entitlements macos/Runner/Release.entitlements; do
  /usr/libexec/PlistBuddy -c "Delete :keychain-access-groups" "$f"
done

flutter build macos --release --dart-define=MACOS_LEGACY_KEYCHAIN=true \
  --dart-define=GOOGLE_DESKTOP_CLIENT_ID=<데스크톱 클라이언트 ID> \
  --dart-define=GOOGLE_DESKTOP_CLIENT_SECRET=<데스크톱 클라이언트 보안 비밀>
```

권한을 뺀 entitlements 파일은 커밋하지 않는다. 임시 서명은 빌드할 때마다 달라지므로, 새 버전을 실행하면 macOS가 키체인 접근을 다시 물을 수 있다.

### 설치 파일

앱과 응용 프로그램 폴더 바로가기를 담은 DMG로 만든다. 받은 사람은 DMG를 열어 앱을 응용 프로그램 폴더로 끌어 놓는다.

```sh
stage=$(mktemp -d)
cp -R build/macos/Build/Products/Release/email_groups.app "$stage/"
ln -s /Applications "$stage/Applications"
mkdir -p build/macos/installer
hdiutil create -volname "메일 묶어보기" -srcfolder "$stage" -ov -format UDZO \
  build/macos/installer/email-groups-0.1.0.dmg
```

Apple 개발자 서명과 공증이 없는 앱은 내려받아 열면 macOS가 실행을 막는다. 시스템 설정 > 개인정보 보호 및 보안에서 "그래도 열기"를 눌러야 실행된다. 경고 없이 나눠 주려면 유료 Apple Developer Program 계정의 Developer ID로 서명하고 Apple의 공증을 받아야 한다.

### GitHub Actions에서 빌드하기

`.github/workflows/macos.yml`이 서명 팀 없이 빌드하는 위 과정을 macOS 실행기에서 돌리고, 만든 앱을 10초간 실행해 바로 종료되지 않는지 본다. 도는 조건과 Secrets 설정은 Windows와 같다. 실행 화면의 Artifacts에서 `macos-dmg`를 내려받는다.

빌드, 10초 실행, DMG 생성까지 확인했다. 화면이 제대로 나오는지, 로그인과 키체인 보관이 되는지, 내려받은 DMG를 다른 Mac에서 여는 과정은 확인하지 못했다.

## Windows

### 필요한 것

- Windows 10 이상
- Visual Studio 2022와 "C++를 사용한 데스크톱 개발" 워크로드

### 실행과 빌드

```sh
flutter run -d windows --dart-define=GOOGLE_DESKTOP_CLIENT_ID=<데스크톱 클라이언트 ID> --dart-define=GOOGLE_DESKTOP_CLIENT_SECRET=<데스크톱 클라이언트 보안 비밀>

flutter build windows --release --dart-define=GOOGLE_DESKTOP_CLIENT_ID=<데스크톱 클라이언트 ID> --dart-define=GOOGLE_DESKTOP_CLIENT_SECRET=<데스크톱 클라이언트 보안 비밀>
```

결과물은 `build\windows\x64\runner\Release\` 폴더다. 실행 파일과 DLL, `data` 폴더가 함께 있어야 하므로 폴더째로 옮긴다. 받는 쪽 컴퓨터에 Visual C++ 재배포 가능 패키지가 없으면 실행되지 않으므로, `msvcp140.dll`, `vcruntime140.dll`, `vcruntime140_1.dll`을 `C:\Windows\System32`에서 이 폴더로 복사해 함께 넣는다.

### 설치 파일

[Inno Setup](https://jrsoftware.org/isinfo.php) 6으로 만든다. 스크립트는 `windows/installer/email_groups.iss`다. 앱을 빌드한 뒤 저장소 최상위에서 실행한다.

```sh
"C:\Program Files (x86)\Inno Setup 6\ISCC.exe" /DAppVersion=0.1.0 windows\installer\email_groups.iss
```

결과물은 `build\windows\installer\email-groups-setup-<버전>.exe`다. 설치 파일의 동작은 다음과 같다.

- 관리자 권한 없이 현재 사용자 계정에만 설치한다.
- 시작 메뉴에 "메일 묶어보기" 바로가기를 만들고, 바탕 화면 바로가기는 고르면 만든다.
- Windows의 앱 목록에서 제거할 수 있다.
- 스크립트의 `AppId`는 설치된 앱을 구분하는 값이다. 바꾸면 새 버전이 이전 버전 위에 덮어 설치되지 않는다.

설치 파일에 코드 서명을 하지 않았으므로, 내려받아 실행하면 Windows가 "알 수 없는 게시자" 경고를 띄운다. 공개 배포 전에 코드 서명 인증서가 필요하다.

### GitHub Actions에서 빌드하기

`.github/workflows/windows.yml`이 위 과정을 Windows 실행기에서 그대로 돌린다. PR(문서만 바뀐 경우는 제외), `v`로 시작하는 태그 푸시, 수동 실행에서 돈다. 실행 화면의 Artifacts에서 두 가지를 내려받을 수 있다.

- `windows-installer`: 설치 파일
- `windows-portable`: 설치 없이 실행하는 폴더

Google 로그인이 되는 빌드를 만들려면 저장소 Settings > Secrets and variables > Actions에 `GOOGLE_DESKTOP_CLIENT_ID`와 `GOOGLE_DESKTOP_CLIENT_SECRET`를 등록한다. 등록하지 않으면 샘플 데이터만 쓸 수 있는 빌드가 된다. 이 값은 실행 파일 안에 들어가므로, 설치 파일을 받은 사람은 꺼내 볼 수 있다.

빌드와 설치 파일 생성까지 확인했고, 만든 설치 파일을 Windows에서 설치해 실행해 보지는 못했다. 로그인할 때 Windows 방화벽이 로컬 주소 접속을 묻는 창을 띄우는지도 확인하지 못했다.

## 데스크톱 창 설정

세 플랫폼 모두 기본 창 크기를 1280x800, 창 제목을 "메일 묶어보기"로 맞췄다.

- Linux: `linux/runner/my_application.cc`
- macOS: `macos/Runner/Base.lproj/MainMenu.xib`(크기), `macos/Runner/MainFlutterWindow.swift`(제목), `macos/Runner/Info.plist`의 `CFBundleDisplayName`(Dock과 Finder에 보이는 이름)
- Windows: `windows/runner/main.cpp`. 제목은 소스 파일 인코딩에 영향받지 않도록 유니코드 이스케이프로 적었다.

실행 파일 이름과 Windows 파일 속성의 제품 이름은 `email_groups` 그대로다.

## 프로젝트 폴더를 만든 방법

`macos/`와 `windows/`는 Linux 컴퓨터에서 다음 명령으로 만들었다. 폴더를 만드는 것은 어느 운영체제에서나 되지만, 빌드는 해당 운영체제에서만 할 수 있다.

```sh
flutter create --platforms=macos,windows --project-name email_groups --org com.example .
```
