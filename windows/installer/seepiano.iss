; SEEPIANO Windows 安装包脚本（Inno Setup 6）
; 编译： ISCC.exe seepiano.iss   → 输出 dist\SEEPIANO-Setup-0.1.0.exe
#define MyAppName "SEEPIANO"
#define MyAppVersion "0.1.0"
#define MyAppPublisher "Lrs2233"
#define MyAppURL "https://github.com/Lrs2233"
#define MyAppExeName "midi_waterfall.exe"

[Setup]
AppId={{8E9E7C51-2EAF-4C31-9F2B-5A5E3A1F7A11}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\SEEPIANO
DefaultGroupName=SEEPIANO
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\..\dist
OutputBaseFilename=SEEPIANO-Setup-0.1.0
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=force
RestartApplications=no
AppMutex=Local\SEEPIANO_SINGLE_INSTANCE

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务："

[Files]
Source: "..\..\build\windows\x64\runner\Release\midi_waterfall.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\build\windows\x64\runner\Release\flutter_windows.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\build\windows\x64\runner\Release\midi_waterfall_native.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\build\windows\x64\runner\Release\native_assets.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\build\windows\x64\runner\Release\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\SEEPIANO"; Filename: "{app}\{#MyAppExeName}"
Name: "{autoprograms}\卸载 SEEPIANO"; Filename: "{uninstallexe}"
Name: "{autodesktop}\SEEPIANO"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "启动 SEEPIANO"; Flags: nowait postinstall skipifsilent
