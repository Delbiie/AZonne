; AZonne Nightly — Inno Setup 6 script.
; Build: iscc /DStagingDir=<dir> AZonne-nightly.iss
; Installs beside the stable AZonne (own AppId, own folder) so both can run.

#ifndef MyAppName
  #define MyAppName "AZonne Nightly"
#endif
#ifndef MyAppVersion
  #define MyAppVersion "5.1.0-nightly.20261211"
#endif
#ifndef StagingDir
  #define StagingDir "..\..\outputs\nightly\staging"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\outputs\nightly"
#endif

[Setup]
AppId={{B9F2E4A1-8C3D-4E5F-9A1B-20261211NIGHT}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher=AZonne
AppPublisherURL=https://github.com/Delbiie/AZonne
DefaultDirName={localappdata}\Programs\AZonne Nightly
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=AZonne-Setup-5.1.0-nightly-20261211-x64
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\AZonne.exe
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Additional icons:"; Flags: checkedonce

[Files]
Source: "{#StagingDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\Start-AZonne.vbs"; IconFilename: "{app}\AZonne.exe"; WorkingDir: "{app}"
Name: "{group}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\Start-AZonne.vbs"; IconFilename: "{app}\AZonne.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\Start-AZonne.vbs"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent shellexec

[UninstallDelete]
Type: filesandordirs; Name: "{app}\userdata"
