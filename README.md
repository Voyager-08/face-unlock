# Face Unlock（Windows 人脸解锁）

基于普通 RGB 摄像头的 Windows 人脸解锁程序。它不是 Windows Hello，而是自建的 **凭据提供程序（Credential Provider）**：在真实锁屏界面后台静默识别，识别成功后自动提交登录凭据完成解锁，不需要点击任何按钮。

## 特性

- 2D 面部轮廓关键点（MediaPipe Face Landmarker）+ 归一化成对距离矩阵（EDM）匹配，仅用普通摄像头，不需要红外/3D 硬件
- 多姿态模板录入，对轻微转头/距离变化更稳
- 锁屏时自动唤醒识别，成功后自动解锁；失败不影响密码/PIN/指纹登录
- 低内存：常驻父进程约 30 MB；识别工作进程按需启动，闲置 2 分钟自动退出
- 系统托盘黄色笑脸图标；右键“状态面板”可查看进程、内存、模板参数、最近识别结果
- 状态面板支持“录入人脸”“测试识别”“释放内存”“摄像头选择”
- 标准 Windows 安装包（Inno Setup），带卸载程序、开始菜单与“添加/删除程序”条目

## 目录结构

```
app/         运行时（会装进安装目录，只有这些 .py）
  paths.py     全项目唯一的路径定义：根目录、data、logs、models、模型文件
  agent.py     常驻父进程：托盘 + 命名管道 + 按需拉起 worker
  worker.py    识别工作进程（OpenCV + MediaPipe）
  face_engine.py 关键点 / 描述子 / 模板 / 匹配
  enroll.py    人脸录入；verify.py 实时验证
  status_ui.py 状态面板
cp/          C++ 凭据提供程序（锁屏集成）
  FaceUnlockCP.cpp / .def / build.bat
  tests/        CP 与 LSA 的联调小程序（不发布）
scripts/     安装与运维脚本（会随安装包发布）
  register.ps1 / unregister.ps1 / stop_agent.ps1
  setup_credential.ps1 / first_run.ps1 / set_auth.ps1 / start_agent.cmd
models/      MediaPipe face_landmarker.task
tools/       开发诊断脚本（不发布）：selftest / camera_test / impostor_test / pipe_client / verify_logon
installer/   FaceUnlock.iss（安装脚本）与 build.ps1（打包）
```

安装后的目录长这样（只有运行需要的东西）：

```
C:\Program Files\FaceUnlock\
  app\             Python 源码（运行时）
  runtime\         自包含 Python 运行时（完整解释器 + 站点包）
  models\          模型
  scripts\         注册/配置脚本
  cp\FaceUnlockCP.dll
  data\            密码、人脸模板、摄像头设置（普通用户可写）
  logs\            运行日志
```

## 路径约定（不要写死路径）

- 所有路径只在 `app/paths.py` 里算一次：根目录 = `app/` 的上一级，开发时是仓库根，安装后是安装目录。
- 需要改根目录时用环境变量 `FACEUNLOCK_HOME`，不要再改代码。
- C++ 凭据提供程序不再写死盘符：由 DLL 自身位置反推安装根目录；仍可用 `HKLM\SOFTWARE\FaceUnlockCP` 下的 `ConfigPath` / `LogPath` / `PipeName` 覆盖。
- PowerShell 脚本一律用 `-Root` 参数（默认脚本上一级目录），不出现具体盘符。
- 不要用 `C:\Program Files\PowerShell\7\pwsh.exe` 这类固定解释器路径，统一用系统自带的 `System32\WindowsPowerShell\v1.0\powershell.exe`。

## 安装

1. 运行 `FaceUnlockSetup-1.3.4.exe`（需要管理员权限）
2. 安装结束时会提示配置：
   - 输入当前 Windows 账户密码（以 DPAPI 机器级加密保存，仅本机可解）
   - 跟随摄像头提示完成多姿态人脸录入
3. 按 `Win+L` 锁屏，正对摄像头即可自动解锁

> 安装包内置自包含的 Python 运行时（基础解释器 + 站点包），不依赖目标机器安装 Python，也不写死构建机路径。

## 使用

- 锁屏后无需操作，正对摄像头 1–2 秒即可自动解锁
- 托盘右键：状态面板 / 释放内存 / 退出
- 状态面板：查看内存、阈值、最近识别；录入人脸、测试识别、切换摄像头
- 「启动服务 / 停止服务」是同一个切换按钮；「开启自启 / 关闭自启」是独立按钮，只影响登录时是否自动拉起，不影响当前运行
- 锁屏自动解锁、测试识别、测试锁屏、释放内存都需要服务在运行；服务未启动时相关按钮置灰并提示先启动服务
- 锁屏瞬间后台会提前打开并持有摄像头，避免锁屏后摄像头打不开导致识别失败；解锁后自动释放
- 重新录入后新模板立即生效（识别进程会自动重启）
- 识别满 3 次后识别进程自动释放内存，服务保持常驻；锁屏期间摄像头保持到解锁后再释放

## 卸载

设置 → 应用 → 已安装的应用 → Face Unlock → 卸载，或开始菜单里的“卸载 Face Unlock”。

卸载会移除凭据提供程序注册、计划任务，并删除 `data\`（账户密码、人脸模板）与 `logs\`。

## 从源码构建

依赖：

- Windows 10/11 x64
- Visual Studio（含 C++ 生成工具与 Windows SDK）
- Python 3.13
- Inno Setup 6

步骤：

1. 建虚拟环境并装依赖（在仓库根目录）：
   ```powershell
   python -m venv .venv
   .\.venv\Scripts\python.exe -m pip install opencv-python mediapipe pywin32 pystray pygrabber pillow
   ```
2. 编译凭据提供程序（产物留在 `cp\FaceUnlockCP.dll`，不会污染安装目录）：
   ```powershell
   cp\build.bat
   ```
3. 打包安装程序：
   ```powershell
   powershell -ExecutionPolicy Bypass -File installer\build.ps1
   ```
4. 产物：`installer\output\FaceUnlockSetup-1.3.4.exe`

> 打包只拷 `app / models / scripts / cp\FaceUnlockCP.dll` 和自包含运行时到 `installer\stage`：
> 运行时 = `.venv\pyvenv.cfg` 里 `home` 指向的基础 Python（剔除其站点包）+ `.venv` 的站点包，
> 不带 `pyvenv.cfg`，目标机器无需安装 Python。源码、测试脚本、`.obj/.cpp`、`__pycache__` 都不会进安装包。

## 常见问题

**装完之后安装目录里一堆工程文件？**
旧版打包脚本把 `src\*`、`cp\*`（含 .cpp/.obj/.exe）和源码直接塞进安装目录，而且 `cp\build.bat`
是在安装目录里编译的，构建产物就落在了程序目录里。现在 `installer\build.ps1` 只暂存运行文件，
安装脚本还会在升级时主动删掉旧的 `src\`、`.venv\` 与 `cp\` 下的源码/中间产物。

**锁屏没有出现“人脸解锁”磁贴？**
1. 确认已保存密码：`C:\Program Files\FaceUnlock\data\credential.json` 存在
2. 确认代理在跑：`schtasks /query /tn FaceUnlockAgent`
3. 看日志：`logs\cp.log`（凭据提供程序）、`logs\agent.log`（代理）

**锁屏完全没有“人脸解锁”磁贴、logs 里没有 cp.log？**
凭据提供程序注册没进 64 位注册表视图，或 64 位视图里残留着指向已删除目录的旧注册，
64 位 LogonUI 读不到/加载失败。1.3.2 起注册改用 `reg.exe /reg:64` 显式写 64 位视图
（与进程位数无关），写入前清理两个视图的旧注册，写入后回读校验。
旧版本可直接重跑 `scripts\register.ps1 -Root <安装目录>` 修复。

**人脸识别成功，但锁屏提示“凭据无效 / 用户名或密码不正确”？**
说明凭据提供程序提交的 Windows 账户密码被 LSA 拒绝，不是人脸识别失败。常见原因：
1. 安装时输入的是 **PIN / 本地旧密码**，而不是 Microsoft 账户密码。PIN 只能用于 Windows Hello，不能作为凭据提交；请打开状态面板「设置登录密码」，输入 `account.microsoft.com` 的登录密码，脚本会先用 `LogonUser` 校验，校验不过不会保存。
2. 系统开启了“仅允许 Windows Hello 登录 Microsoft 账户”（`HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\PasswordLess\Device\DevicePasswordLessBuildVersion = 2`）。关闭它（设为 `0`，或到“设置 → 账户 → 登录选项”关闭），注销/重启后再设置密码。

排查可运行 `tools\verify_logon.py`（用保存的凭据做一次 `LogonUser`）。旧版本保存的密码若本身正确，升级不会改变它；若是重新安装，`data\` 会被清空并重新询问密码。

1.3.4 起，设置窗口会显示账户下拉框（本机/域账户、Microsoft 账户、Azure AD 账户），可直接修改账户。本地账户即使登录过 Microsoft 商店留下邮箱，也不会再被误判成 Microsoft 账户。若确认密码正确但校验仍失败，可在提示框选“是”跳过校验保存并锁屏测试一次，然后看 `logs\cp.log` 的 `ReportResult status=...`。

**锁屏后摄像头打不开 / 识别一直失败？**
Windows 锁屏后新打开摄像头常被系统拒绝。1.3.0 起代理监听锁屏事件，锁屏瞬间就提前打开并持有
摄像头句柄，识别直接复用；解锁后释放。若仍失败，看 `logs\worker.log` 里 `prewarm` 是否成功，
并确认没有其他程序独占摄像头。

**换了安装路径 / 手工拷贝目录后不工作？**
路径都由程序自身位置推导，直接整目录搬走即可；只有注册表里的 `InstallPath` 需要重新跑
`scripts\register.ps1 -Root <新目录>` 覆盖。

## 安全说明（务必阅读）

- **没有活体检测**：一张照片可能通过识别。请勿用于高安全场景。
- 账户密码以 **DPAPI 机器级** 加密保存在 `data\credential.json`，本机管理员/SYSTEM 可解密。
- 识别完全本地进行，不上传任何数据。
- 仅支持“已登录后的锁屏”；冷启动登录界面不显示（代理尚未启动）。
- 解锁失败不会影响密码/PIN/指纹登录；随时可通过“设置 → 应用”卸载。

## 许可

本项目代码采用 MIT 许可。第三方组件见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
