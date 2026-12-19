; Aufruf: ISCC.exe /DAppVersion=1.0.0 installer\windows\denns_downloader.iss
#ifndef AppVersion
  #error AppVersion fehlt (Aufruf mit /DAppVersion=X.Y.Z)
#endif

[Setup]
; Die AppId darf sich nie ändern, sonst erkennt das Setup ältere Versionen nicht.
AppId={{3B9A6F14-8D21-4C7E-A5F2-6E0C9B47D1A8}
AppName=Denn's Downloader
AppVersion={#AppVersion}
AppPublisher=Cooper81
AppCopyright=Copyright (c) 2026 Cooper81
DefaultDirName={localappdata}\Programs\Denns Downloader
DefaultGroupName=Denn's Downloader
DisableProgramGroupPage=yes
; Installation pro Benutzer: Updates laufen ohne Administratorabfrage.
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\denns_downloader.exe
OutputDir=..\..\dist
OutputBaseFilename=denns-downloader-{#AppVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "german"; MessagesFile: "compiler:Languages\German.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Denn's Downloader"; Filename: "{app}\denns_downloader.exe"
Name: "{autodesktop}\Denn's Downloader"; Filename: "{app}\denns_downloader.exe"; Tasks: desktopicon

[Run]
; Ohne "skipifsilent": Nach einem Update aus der App startet sie wieder.
Filename: "{app}\denns_downloader.exe"; Description: "{cm:LaunchProgram,Denn's Downloader}"; Flags: nowait postinstall
