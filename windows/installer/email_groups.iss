; Inno Setup 스크립트. 저장소 최상위에서 다음처럼 실행한다.
;   ISCC.exe /DAppVersion=1.0.0 windows\installer\email_groups.iss
; 먼저 flutter build windows --release로 앱을 빌드해 두어야 한다.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#define AppName "메일 묶어보기"
#define AppExe "email_groups.exe"
#define BuildDir "..\..\build\windows\x64\runner\Release"

[Setup]
; AppId는 설치된 앱을 구분하는 값이다. 바꾸면 이전 버전 위에 덮어 설치되지 않는다.
AppId={{6B0C2E4D-7A1F-4C3B-9E58-2D4F6A8B1C37}
AppName={#AppName}
AppVersion={#AppVersion}
DefaultDirName={autopf}\EmailGroups
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
; 관리자 권한 없이 현재 사용자 계정에만 설치한다.
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\..\build\windows\installer
OutputBaseFilename=email-groups-setup-{#AppVersion}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
#if FileExists(AddBackslash(CompilerPath) + "Languages\Korean.isl")
Name: "korean"; MessagesFile: "compiler:Languages\Korean.isl"
#endif
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
