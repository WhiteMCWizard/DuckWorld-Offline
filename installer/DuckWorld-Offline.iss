; Wizard for DuckWorld Offline. Build the DLL first, then run build-windows-installer.bat.

#ifndef MyAppVersion
  #define MyAppVersion "dev"
#endif
#ifndef DllPath
  #define DllPath "..\bin\Release\net35\Assembly-CSharp.dll"
#endif

#define GameUrl "https://archive.org/download/duck-world-installer_202312/DuckWorld-installer.exe"
#define GameSha256 "a799270de65987271edf473f5fbfb2670011d21ce1bccafbe2ddd17775196497"
#define GameSetup "DuckWorld-installer.exe"

[Setup]
AppId=DuckWorld-Offline
AppName=DuckWorld Offline
AppVersion={#MyAppVersion}
AppPublisherURL=https://github.com/WhiteMCWizard/DuckWorld-Offline
DefaultDirName={commonpf32}\DuckWorld
DisableDirPage=yes
DisableProgramGroupPage=yes
DirExistsWarning=no
PrivilegesRequired=admin
; The game brings its own uninstaller, two of them would only argue.
Uninstallable=no
; Room for the game (800 MB) plus its download (250 MB), which Setup can't see by itself.
ExtraDiskSpaceRequired=1153433600
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
OutputDir=..\dist
OutputBaseFilename=DuckWorld-Offline-Installer

[Languages]
Name: "nl"; MessagesFile: "compiler:Languages\Dutch.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
nl.DownloadTitle=DuckWorld downloaden
nl.DownloadText=De eendjes zijn onderweg. Het spel is ongeveer 250 MB, dus dit kan even duren.
nl.InstallTitle=DuckWorld installeren
nl.InstallText=Het spel wordt uitgepakt. Dit duurt meestal niet lang.
nl.DownloadCancelled=Het downloaden is geannuleerd.
nl.DownloadFailed=Het downloaden van DuckWorld is mislukt. Controleer je internetverbinding en probeer het opnieuw.
nl.InstallFailed=De installatie van DuckWorld is mislukt (code %1).
nl.GameNotFound=DuckWorld is niet gevonden in %1.
nl.BackupFailed=Er kon geen back-up van het originele spelbestand worden gemaakt.
nl.StartGame=DuckWorld starten

en.DownloadTitle=Downloading DuckWorld
en.DownloadText=The ducks are on their way. The game is about 250 MB, so this can take a while.
en.InstallTitle=Installing DuckWorld
en.InstallText=Unpacking the game. This usually doesn't take long.
en.DownloadCancelled=The download was cancelled.
en.DownloadFailed=DuckWorld could not be downloaded. Check your internet connection and try again.
en.InstallFailed=Installing DuckWorld failed (code %1).
en.GameNotFound=DuckWorld was not found in %1.
en.BackupFailed=The original game file could not be backed up.
en.StartGame=Start DuckWorld

[Dirs]
; Normal users may write to the whole game folder, so BepInEx and plugins never need admin rights.
; That includes the exe and uninstall.exe: handy for mods, but any local user can change them too.
Name: "{app}"; Permissions: users-modify

[Files]
Source: "{#DllPath}"; DestDir: "{app}\DuckWorld_Data\Managed"; DestName: "Assembly-CSharp.dll"; Flags: ignoreversion

[Run]
Filename: "{app}\DuckWorld.exe"; Description: "{cm:StartGame}"; Flags: postinstall nowait skipifsilent

[Code]
var
  DownloadPage: TDownloadWizardPage;
  InstallPage: TOutputMarqueeProgressWizardPage;

procedure InitializeWizard;
begin
  DownloadPage := CreateDownloadPage(CustomMessage('DownloadTitle'), CustomMessage('DownloadText'), nil);
  DownloadPage.ShowBaseNameInsteadOfUrl := True;
  InstallPage := CreateOutputMarqueeProgressPage(CustomMessage('InstallTitle'), CustomMessage('InstallText'));
end;

{ These return an error message, or an empty string when everything went fine. }

function DownloadGame: String;
begin
  Result := '';
  DownloadPage.Clear;
  { Setup refuses the file if the checksum is off, because it runs as admin next. }
  DownloadPage.Add('{#GameUrl}', '{#GameSetup}', '{#GameSha256}');
  DownloadPage.Show;
  try
    try
      DownloadPage.Download;
    except
      Log('Download failed: ' + GetExceptionMessage);
      if DownloadPage.AbortedByUser then
        Result := CustomMessage('DownloadCancelled')
      else
        Result := CustomMessage('DownloadFailed') + #13#10#13#10 + GetExceptionMessage;
    end;
  finally
    DownloadPage.Hide;
  end;
end;

function InstallGame: String;
var
  Code: Integer;
begin
  Result := '';
  InstallPage.Show;
  try
    InstallPage.Animate;
    { /D has to come last and without quotes, NSIS is picky like that. }
    if not Exec(ExpandConstant('{tmp}\{#GameSetup}'), ExpandConstant('/S /D={app}'), '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
      Result := FmtMessage(CustomMessage('InstallFailed'), [IntToStr(Code)]);
  finally
    InstallPage.Hide;
  end;
end;

function BackupOriginal: String;
var
  Dll: String;
begin
  Result := '';
  Dll := ExpandConstant('{app}\DuckWorld_Data\Managed\Assembly-CSharp.dll');
  if not FileExists(Dll) then
    Result := FmtMessage(CustomMessage('GameNotFound'), [ExpandConstant('{app}')])
  { Keep an existing backup: by now the current DLL could be a patched one. }
  else if not FileExists(Dll + '.original') and not CopyFile(Dll, Dll + '.original', True) then
    Result := CustomMessage('BackupFailed');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := DownloadGame;
  if Result = '' then
    Result := InstallGame;
  if Result = '' then
    Result := BackupOriginal;
end;
