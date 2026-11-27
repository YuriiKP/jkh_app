; Inno Setup script для Jkh (Windows x64).
; Собрать: ISCC.exe installer\jkh.iss   (или scripts\build-windows-release.ps1)
; Результат: installer\Output\Jkh-<version>-Setup.exe
;
; Версию можно передать извне: ISCC.exe /DAppVersion=1.2.3 installer\jkh.iss

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

#define AppName "Jkh"
#define AppExe "jkh_app.exe"
#define BuildDir "..\build\windows\x64\runner\Release"

[Setup]
AppId={{9C3B7E2A-6F4D-4A1E-9B2C-7D5E8F1A3B6C}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Jkh
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=Output
OutputBaseFilename=Jkh-{#AppVersion}-Setup
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#AppExe}
SetupIconFile=..\windows\runner\resources\app_icon.ico

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "Создать ярлык на рабочем столе"; GroupDescription: "Дополнительно:"

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Registry]
; Протокол jkh:// (импорт подписки из браузера/панели)
Root: HKCR; Subkey: "jkh"; ValueType: string; ValueName: ""; ValueData: "URL:Jkh"; Flags: uninsdeletekey
Root: HKCR; Subkey: "jkh"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""; Flags: uninsdeletekey
Root: HKCR; Subkey: "jkh\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\{#AppExe},0"; Flags: uninsdeletekey
Root: HKCR; Subkey: "jkh\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExe}"" ""%1"""; Flags: uninsdeletekey

[Run]
; postinstall по умолчанию запускает программу с правами исходного (неэлевированного)
; пользователя, а jkh_app.exe требует администратора -> CreateProcess 740 (требуется
; повышение). runascurrentuser оставляет права установщика, shellexec дал бы UAC-запрос.
Filename: "{app}\{#AppExe}"; Description: "Запустить {#AppName}"; Flags: nowait postinstall skipifsilent runascurrentuser
