# 在另一台 Windows 电脑上使用 PhoneBox Motion

适用于已经装好 **PhoneBox Motion**、能播放本地壁纸的同一台平板。视频由平板本地解码。电脑只提供参数和显示设置。仓库没有视频、配对密钥、用户配置或签名密钥。

## 第一次连接笔记本

1. 在 Windows x64 上[下载 ZIP](https://github.com/mzzzmnq/phonebox/archive/refs/heads/codex/phonebox-motion.zip)，完整解压后双击根目录的 **Install-Motion.cmd**。也可以用下方的 Git 命令。先保存已有的 PhoneBox 设置页，使用日常登录账户运行。
2. 安装程序会联网还原依赖并在笔记本上构建。优先使用已安装的 .NET 10 SDK，缺少时下载并校验独立 SDK。有本地固定 E 盘时缓存到 `E:\Download`，否则用当前用户的下载目录。等到窗口提示 `PhoneBox Motion is running`。
3. 用笔记本浏览器打开 [PhoneBox 设置](http://127.0.0.1:8765/)，在 Wi-Fi 设置中启用局域网连接，保存并按页面提示重启。平板和笔记本需能在局域网内互相访问。
4. 如果 **Motion** 的页面总览已能选择这台笔记本，点选即可。否则在笔记本生成配对码。用平板相机扫**第二个二维码（配对）**，选 **PhoneBox Motion** 打开，核对电脑名称和校验码后确认。第一个码用于下载原版应用，无需扫码安装。
5. 长按平板页面空白处，在总览顶部选择要显示的电脑。每台主机单独配对。原版 PhoneBox 和 Motion 的配对记录独立。日常使用无需 USB 线或无线调试。

## 使用 Git

首次获取时，在希望存放项目的目录打开 PowerShell。

```powershell
git clone --depth 1 --single-branch -b codex/phonebox-motion https://github.com/mzzzmnq/phonebox.git PhoneBox-Motion
Set-Location PhoneBox-Motion
.\Install-Motion.cmd
```

后续在该目录运行 `git pull --ff-only`，成功后再运行 `.\Install-Motion.cmd`。拉取代码不会替换已经运行的程序。

## 安装范围和回退

- 支持默认配置和端口 8765。已有标准计划任务或便携程序时，安装程序会尝试沿用原路径。新安装的程序位于 `%LOCALAPPDATA%\PhoneBox\app\PhoneBoxAgent.exe`，不会另外创建开机任务。若使用自定义参数，可先运行 `.\Install-Motion.cmd -BuildOnly`，再手动沿用原启动方式。
- 安装窗口显示旧程序和配置的备份位置。需要回退时退出该机 Agent，将备份的程序恢复到原路径。配置和证书只在需要时从该机的备份恢复。不要把另一台电脑的配置或证书复制过来。
- 平板的 Motion 版本号为 0.10.20。电脑端只在 Motion 构建中为这一版本返回本地视频标识和卡片透明度，保留笔记本自己的页面及设备配置。该版客户端只上报版本号，同版本的其他客户端也会收到这一显示设置。原版 0.11.6 沿用普通壁纸逻辑。没有本地视频的新平板无法只靠这个仓库恢复视频。
- 本分支保留了固定版 0.10.20+fixed.2 的更新限制，包含部分后续修补。请参阅[固定版版本说明](README.md#fixed2-安全修补2026-12-23)。此处的 Android 工程会生成独立包名的本地签名应用。已装好 Motion 的平板不用重新编译或覆盖安装。

## 安装失败时

安装器用进程 ID 和创建时间核对 Agent。计划任务模式还会核对启动路径和单次运行的实例 ID，只停止已确认的那一次运行。若当前账户无法查看任务实例，可用 `Install-Motion.cmd -BuildOnly` 仅构建，不替换正在使用的程序。

- 启动或检查失败后，安装器会重新确认进程和任务均已退出，再核对程序文件并尝试还原。只有本次请求停止的旧实例才会尝试按原方式重启，并检查本机端口和配置路径。安装前未运行的旧程序保持停止。
- 若提示 `Rollback incomplete`，先保留窗口中的错误和备份路径。核实是否有其他实例、排队任务或文件变化。确认没有程序使用该路径后，再按上面的回退步骤操作。若原程序已还原但启动失败，请检查启动方式。脚本不会用备份覆盖当前配置或证书。

## 离线回归

在仓库根目录运行以下命令。也可以用 PowerShell 7 的 `pwsh.exe` 运行同一个脚本。

```powershell
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\stable\Test-MotionRollback.ps1
```

测试只加载安装器中的相关函数，在临时目录用文本文件验证替换、回退和备份。进程、任务计划程序、端口和 HTTP 检查均为模拟，覆盖启动延迟或失败、停止报错、实例变化、文件冲突和回退失败。测试不构建或启动 Agent，不访问电脑的真实配置、网络或平板。实际计划任务权限和启动时序仍需在隔离的 Windows 环境验证。
