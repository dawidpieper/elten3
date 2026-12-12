#ifndef SourceDir
#define SourceDir "..\..\dist\windows\Elten"
#endif

#ifndef OutputDir
#define OutputDir "..\..\dist\windows"
#endif

#ifndef OutputBaseFilename
#define OutputBaseFilename "EltenSetup"
#endif

[Setup]
AppId={{9FE2B24B-49F4-4D0B-A36B-31F267F9B114}
AppName=ELTEN
AppVersion=ELTEN 3.0
AppVerName=ELTEN 3.0
AppPublisher=Dawid Pieper
AppPublisherURL=https://elten.link
AppSupportURL=https://elten.link/
AppUpdatesURL=https://elten.link
AppCopyright=Copyright (C) 2014-2021 Dawid Pieper
DefaultDirName={autopf}\ELTEN
DefaultGroupName=ELTEN
AllowNoIcons=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
Compression=Lzma2/ultra
SolidCompression=yes
RestartIfNeededByRun=no
PrivilegesRequiredOverridesAllowed=commandline dialog
LicenseFile=gpl-3.0.txt
WizardStyle=modern

#define Use_UninsHs_Default_CustomMessages

[InstallDelete]
Type: filesandordirs; Name: "{app}\*"

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "hr"; MessagesFile: "Croatian.isl"
Name: "hu"; MessagesFile: "compiler:Languages\Hungarian.isl"
Name: "ja"; MessagesFile: "compiler:Languages\Japanese.isl"
Name: "lt"; MessagesFile: "Lithuanian.isl"
Name: "pl"; MessagesFile: "compiler:Languages\Polish.isl"
Name: "pt"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "ro"; MessagesFile: "Romanian.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}";

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: "ignoreversion createallsubdirs recursesubdirs"

[Icons]
Name: "{group}\ELTEN"; Filename: "{app}\elten.exe"
Name: "{group}\{cm:ProgramOnTheWeb,ELTEN}"; Filename: "https://elten-net.eu"
Name: "{group}\{cm:UninstallProgram,ELTEN}"; Filename: "{uninstallexe}"
Name: "{commondesktop}\ELTEN"; Filename: "{app}\elten.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\elten.exe"; Description: "{cm:LaunchProgram,{#StringChange("ELTEN", '&', '&&')}}"; Flags: nowait postinstall

[INI]
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "de-DE"; Languages: de; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "en-GB"; Languages: en; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "es-PA"; Languages: es; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "fr-FR"; Languages: fr; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "hr-HR"; Languages: hr; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "hu-HU"; Languages: hu; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "ja-JP"; Languages: ja; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "lt-LT"; Languages: lt; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "pl-PL"; Languages: pl; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "pt-BR"; Languages: pt; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "ro-RO"; Languages: ro; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "ru-RU"; Languages: ru; Flags: createkeyifdoesntexist
Filename: "{userappdata}\elten\elten.ini"; Section: "Interface"; Key: "Language"; String: "tr-TR"; Languages: tr; Flags: createkeyifdoesntexist
