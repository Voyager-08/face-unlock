#define AppName "Face Unlock"
#define AppVersion "1.3.3"
#define AppPublisher "Voyager-08"
#define AppURL "https://github.com/Voyager-08/face-unlock"
#define Stage GetEnv("FACEUNLOCK_STAGE")
#define Work GetEnv("FACEUNLOCK_WORK")

[Setup]
AppId={{8F2C1E4A-6B3D-4A7E-9C2F-1D5B8E0A3F64}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}
AppUpdatesURL={#AppURL}
DefaultDirName={autopf}\FaceUnlock
DisableDirPage=no
UsePreviousAppDir=yes
DefaultGroupName=Face Unlock
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
; 注意：不要开启 ArchitecturesInstallIn64BitMode——1.1.x 是 32 位视图安装的，
; 开 64 位视图会让 Inno 找不到旧安装记录，升级时另装一份。
OutputDir={#Work}\output
OutputBaseFilename=FaceUnlockSetup-{#AppVersion}
SetupIconFile={#Work}\face.ico
UninstallDisplayIcon={app}\face.ico
UninstallDisplayName={#AppName}
VersionInfoVersion=1.3.3.0
VersionInfoCompany={#AppPublisher}
VersionInfoDescription={#AppName} Installer
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=no
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务:"

[InstallDelete]
; 清理旧版本留下的源码 / 构建产物，避免安装目录看起来像个工程目录
Type: filesandordirs; Name: "{app}\src"
Type: filesandordirs; Name: "{app}\.venv"
Type: files; Name: "{app}\cp\*.cpp"
Type: files; Name: "{app}\cp\*.def"
Type: files; Name: "{app}\cp\*.obj"
Type: files; Name: "{app}\cp\*.lib"
Type: files; Name: "{app}\cp\*.exp"
Type: files; Name: "{app}\cp\*.pdb"
Type: files; Name: "{app}\cp\*.ilk"
Type: files; Name: "{app}\cp\*.exe"
Type: files; Name: "{app}\cp\*.bat"
; 1.2.1 及以前的 runtime 是 venv 拷贝，残留的 pyvenv.cfg / venv 启动器
; 会让新的完整 Python 仍被当成虚拟环境，升级时必须清掉
Type: files; Name: "{app}\runtime\pyvenv.cfg"
Type: files; Name: "{app}\runtime\Scripts\python*.exe"
Type: files; Name: "{app}\runtime\Scripts\python*.dll"

[Files]
Source: "{#Stage}\runtime\*"; DestDir: "{app}\runtime"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#Stage}\app\*"; DestDir: "{app}\app"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#Stage}\models\*"; DestDir: "{app}\models"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#Stage}\scripts\*"; DestDir: "{app}\scripts"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#Stage}\cp\FaceUnlockCP.dll"; DestDir: "{app}\cp"; Flags: ignoreversion
Source: "{#Stage}\face.ico"; DestDir: "{app}"; Flags: ignoreversion

[Dirs]
; data / logs 需要普通账户可写（识别进程以登录用户身份运行）
Name: "{app}\data"; Permissions: users-modify
Name: "{app}\logs"; Permissions: users-modify

[Icons]
Name: "{group}\Face Unlock 状态面板"; Filename: "{app}\runtime\pythonw.exe"; Parameters: """{app}\app\status_ui.py"""; WorkingDir: "{app}\app"; IconFilename: "{app}\face.ico"
Name: "{group}\Face Unlock 启动"; Filename: "{app}\scripts\start_agent.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\face.ico"
Name: "{group}\卸载 Face Unlock"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Face Unlock"; Filename: "{app}\scripts\start_agent.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\face.ico"; Tasks: desktopicon

[Run]
; 64bit：安装器是 32 位进程，不加该标志 powershell.exe 会被重定向成 32 位，
; 注册表写进 WOW6432Node，64 位 LogonUI 读不到，凭据提供程序不生效
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\scripts\register.ps1"" -Root ""{app}"""; StatusMsg: "正在注册人脸解锁提供程序…"; Flags: 64bit runhidden waituntilterminated
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\scripts\first_run.ps1"" -Root ""{app}"""; Description: "立即配置登录密码并录入人脸"; Flags: 64bit postinstall nowait skipifsilent

[UninstallRun]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\scripts\unregister.ps1"" -Root ""{app}"""; Flags: 64bit runhidden waituntilterminated; RunOnceId: "UnregisterFaceUnlock"

[UninstallDelete]
Type: filesandordirs; Name: "{app}\data"
Type: filesandordirs; Name: "{app}\logs"
Type: filesandordirs; Name: "{app}\app\__pycache__"

[Code]
procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  StopScript: String;
begin
  if CurStep = ssInstall then
  begin
    StopScript := ExpandConstant('{app}\scripts\stop_agent.ps1');
    if FileExists(StopScript) then
      Exec('powershell.exe', '-NoProfile -ExecutionPolicy Bypass -File "' + StopScript + '" -Root "' +
           ExpandConstant('{app}') + '"',
           '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  end;
end;
