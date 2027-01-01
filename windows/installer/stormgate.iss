; Установщик StormGate для Windows. Собирается Inno Setup 6.7:
;   ISCC /DAppVersion=1.0.0 windows\installer\stormgate.iss

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef Source
  #define Source "..\..\build\windows\x64\runner\Release"
#endif
#ifndef Output
  #define Output "..\..\dist"
#endif

[Setup]
AppId={{7B1C6E52-3D0F-4C8A-9E47-5A2F61D8C0B3}
AppName=StormGate
AppVersion={#AppVersion}
AppVerName=StormGate {#AppVersion}
AppPublisher=StormGate
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\StormGate
DisableProgramGroupPage=yes
; Программы лежат там, куда обычная программа писать не может: помощник получает права администратора. Поэтому папку
; не спрашиваем: на другом диске она была бы открыта для записи всем.
PrivilegesRequired=admin
DisableDirPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
WizardStyle=modern
ShowLanguageDialog=auto
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\StormGate.exe
UninstallDisplayName=StormGate
OutputDir={#Output}
OutputBaseFilename=StormGate-windows-x64-setup
Compression=lzma2/max
SolidCompression=yes
; Открытое приложение закрывает код ниже: оно успевает снять соединение и вернуть прокси.
CloseApplications=no

[Languages]
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
ru.StillOpen=StormGate ещё работает. Закройте его через значок рядом с часами и повторите.
en.StillOpen=StormGate is still running. Quit it from the icon next to the clock and try again.
ru.PrepareRemoval=StormGate — удалить личные данные
en.PrepareRemoval=StormGate — remove personal data
ru.RemovalNotice=Удаление программы не затрагивает личные данные пользователей Windows. Для удаления входа, настроек и автозапуска, а также восстановления прокси сначала отмените удаление и запустите ярлык «StormGate — удалить личные данные» из меню Пуск под своей обычной учётной записью (не от администратора). Продолжить удаление файлов программы?
en.RemovalNotice=Uninstall removes program files, not Windows users' personal data. To remove your login, preferences, startup entry and recover your proxy, cancel first and use the Start menu shortcut "StormGate — remove personal data" from your normal Windows account, not as administrator. Continue removing program files?

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[InstallDelete]
; Файлы прошлой версии, которых нет в новой, не должны остаться.
Type: filesandordirs; Name: "{app}\data"
Type: filesandordirs; Name: "{app}\core"

[Files]
Source: "{#Source}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion
Source: "..\..\NOTICE.md"; DestDir: "{app}"; DestName: "NOTICE.txt"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\StormGate"; Filename: "{app}\StormGate.exe"
Name: "{autoprograms}\{cm:PrepareRemoval}"; Filename: "{app}\StormGate.exe"; Parameters: "--prepare-uninstall"
Name: "{autodesktop}\StormGate"; Filename: "{app}\StormGate.exe"; Tasks: desktopicon

[Registry]
; Ссылки stormgate:// из Telegram. При первом запуске приложение повторяет запись для своего пользователя.
Root: HKLM; Subkey: "Software\Classes\stormgate"; ValueType: string; ValueData: "URL:StormGate"; Flags: uninsdeletekey
Root: HKLM; Subkey: "Software\Classes\stormgate"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\stormgate\shell\open\command"; ValueType: string; ValueData: """{app}\StormGate.exe"" ""%1"""

[Run]
Filename: "{app}\StormGate.exe"; Description: "{cm:LaunchProgram,StormGate}"; Flags: nowait postinstall skipifsilent runasoriginaluser

[Code]
const
  { WM_APP + 3, в приложении это App::kLeave. }
  LeaveMessage = 32771;
  { Имена, которые держат приложение и помощник, пока их файлы заняты. }
  Presence = 'Local\StormGate.App,Local\StormGate.Core';

function CloseApp: Boolean;
var
  Window: HWND;
  Attempt: Integer;
begin
  Window := FindWindowByClassName('StormGateWindow');
  if Window <> 0 then
    PostMessage(Window, LeaveMessage, 0, 0);
  for Attempt := 1 to 80 do
  begin
    if not CheckForMutexes(Presence) then
      Break;
    Sleep(250);
  end;
  Result := not CheckForMutexes(Presence);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not CloseApp then
    Result := CustomMessage('StillOpen');
end;

function InitializeUninstall: Boolean;
begin
  Result := CloseApp;
  if not Result then
  begin
    MsgBox(CustomMessage('StillOpen'), mbError, MB_OK);
    Exit;
  end;
  { Administrative uninstall cannot identify the original Windows user reliably.
    Inno Setup ExecAsOriginalUser is not supported at uninstall time.
    Never delete HKCU or user profile files from this elevated process. }
  if not UninstallSilent then
    Result := MsgBox(CustomMessage('RemovalNotice'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES;
end;
