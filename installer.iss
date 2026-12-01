; ─── Inno Setup Script for Max Alsaqaf Player ──────────────────────────────
#define MyAppName "Max Alsaqaf Player"
#define MyAppVersion "1.0.2"
#define MyAppPublisher "Max Alsaqaf"
#define MyAppSerial "MX-2026-9842-ALSAQAF"
#define MyAppExeName "max_alsaqaf.exe"

[Setup]
AppId={{E58C362F-06E5-46D9-B101-729B0D194B4D}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppComments=Serial: {#MyAppSerial}
VersionInfoVersion=1.0.2.0
VersionInfoTextVersion=1.0.2
VersionInfoDescription=Max Alsaqaf Video Player (Serial: {#MyAppSerial})
DefaultDirName={autopf}\MaxAlsaqafPlayer
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
OutputDir=e:\mx\dist
OutputBaseFilename=MaxAlsaqafPlayer_Installer
SetupIconFile=e:\mx\windows\runner\resources\app_icon.ico
WizardSmallImageFile=e:\mx\wizard_logo.bmp
UninstallDisplayIcon={app}\app_logo.ico
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=none
PrivilegesRequiredOverridesAllowed=dialog
ChangesAssociations=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "associatefiles"; Description: "Associate video files (.mp4, .mkv, .avi, .mov, etc.) with Max Alsaqaf Player"; GroupDescription: "File Associations:"

[Files]
Source: "e:\mx\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "e:\mx\windows\runner\resources\app_icon.ico"; DestDir: "{app}"; DestName: "app_logo.ico"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\app_logo.ico"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\app_logo.ico"; Tasks: desktopicon

[Registry]
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "MaxAlsaqafPlayer.Assoc"; Flags: uninsdeletevalue; Tasks: associatefiles
Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "MaxAlsaqafPlayer.Assoc"; Flags: uninsdeletevalue; Tasks: associatefiles
Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "MaxAlsaqafPlayer.Assoc"; Flags: uninsdeletevalue; Tasks: associatefiles
Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "MaxAlsaqafPlayer.Assoc"; Flags: uninsdeletevalue; Tasks: associatefiles
Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "MaxAlsaqafPlayer.Assoc"; Flags: uninsdeletevalue; Tasks: associatefiles

Root: HKA; Subkey: "Software\Classes\MaxAlsaqafPlayer.Assoc"; ValueType: string; ValueName: ""; ValueData: "Video File"; Flags: uninsdeletekey; Tasks: associatefiles
Root: HKA; Subkey: "Software\Classes\MaxAlsaqafPlayer.Assoc\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\app_logo.ico"; Tasks: associatefiles
Root: HKA; Subkey: "Software\Classes\MaxAlsaqafPlayer.Assoc\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Tasks: associatefiles

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
