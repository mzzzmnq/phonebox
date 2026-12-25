# PhoneBox 固定版

> 当前分支使用独立的 PhoneBox Motion 客户端。第二台电脑请按 [Motion 说明](MOTION.md) 操作。以下是固定版基线的说明。

本分支 `codex/phonebox-stable` 供两台 Windows x64 电脑共用一台平板。电脑端基于 [0.10.20](https://github.com/ersinkoc/phonebox/tree/v0.10.20)，平板继续用[官方签名 0.11.6](https://github.com/ersinkoc/phonebox/releases/tag/v0.11.6)。仓库里的 Android 源码随电脑端基线保留，不能用调试签名覆盖平板。无需卸载、清数据或复制配对密钥。

电脑端不启动在线更新服务。配置即使写着 `updates.auto=true`，运行时仍为关闭。检查、更新、变更日志和 USB 安装接口返回 403，平板取 APK 的接口返回 404。轮询和实时流均发送 `update: null`，首页仍保留电量、连接和其他信息。新设备可通过配对页的静态二维码手动下载固定 APK。以后要获取安全修复，需主动评估和重新构建。这个版本不能保证消除平板系统或显示驱动故障。

## 另一台电脑

1. 先拔掉平板 USB 线，避免旧版电脑端自动安装其他 APK。让原有 PhoneBox 在默认端口 8765 运行，关闭未保存的设置页。使用普通用户的 64 位 PowerShell。
2. 首次获取这个分支时执行以下命令。

```powershell
git clone --branch codex/phonebox-stable --single-branch https://github.com/mzzzmnq/phonebox.git phonebox-fixed
Set-Location phonebox-fixed
```

已有仓库时先确认工作区干净，执行 `git fetch origin`、`git switch codex/phonebox-stable` 和 `git pull --ff-only`。不要运行上游安装命令。仅拉取代码不会替换正在运行的程序。

3. 在仓库根目录构建、验证并切换。需要 Python 3.9 或以上执行验证。没有 E 盘时，用 `-DownloadDir 'D:\download'` 指定其他目录。

```powershell
.\stable\Install.ps1 -DownloadSdk -Verify -Activate
```

脚本按需下载官方 .NET 10.0.405 x64 SDK 并校验 SHA-512，依赖从 NuGet 还原。若已有可用的 .NET 10 SDK，可省略 `-DownloadSdk`。只想生成便携版时省略 `-Activate`。验证使用临时配置、独立端口，禁用局域网和真实 USB 设备。切换时会备份原配置及指向旧程序的 PhoneBox 快捷方式，保留原程序。安装路径带时间戳，请勿删除正在使用的目录。

脚本只自动切换单个默认配置的 Agent。自定义参数、服务、任务计划或其他启动器需沿用原参数，手动将其目标改为生成的 PhoneBoxAgent.exe。原先没有运行的主机可直接启动生成的程序。不要让两个版本同时开机启动。

4. 在设置页确认版本锁定。使用原有 Wi-Fi 配对，在平板页面总览选中这台电脑。首次连接的新主机需在自身设置中开启 Wi-Fi 并扫码。主机各自保留本地设置、证书和密钥。请勿把 AppData、配置或备份提交到仓库。
5. 平板长按页面空白处，在“图形”菜单确认“安全”。该选项保存在平板本地。若仍异常重启，保留重启时间和系统日志供诊断。

## Wi-Fi 连接排查

Windows 防火墙按程序路径区分入站规则。新目录中的程序可能需要重新授权。用 `Invoke-RestMethod http://127.0.0.1:8765/api/lan | Select-Object active,port,portProblem` 检查监听。active 为 true 仅代表电脑已监听，还要在平板上测试。若 USB 正常但 Wi-Fi 不通，检查固定版 PhoneBoxAgent.exe 在当前网络配置文件中是否有阻止规则。按需仅允许已配对平板的地址访问该程序的 TCP 端口（默认 8766），不要开放设置端口 8765 或关闭防火墙。若地址由 DHCP 分配，地址变更后需重新核对。

## 可选的首页频率卡片

先检查 LibreHardwareMonitor 的 Web 服务和显卡驱动。运行以下命令会读取当前主机传感器，只替换 home 页各一张原生 CPU、GPU 负载卡片，保留位置、尺寸和其他布局。已是相同卡片时跳过。传感器缺失或布局有歧义时先排查。

```powershell
python stable/cards/phonebox.py
python stable/cards/phonebox.py --apply
```

CPU 为有效核心时钟均值，GPU 为主显卡核心时钟。备份在当前用户的 `.codex/phonebox-backups` 下。撤销卡片用 `python stable/cards/phonebox.py --restore "备份文件路径"`。

## 验证与回退

- `Invoke-RestMethod http://127.0.0.1:8765/api/update` 应返回 pinned 为 true、auto 为 false，status 内无 latest 或 lastCheck。首页不应再显示可用版本。
- `python stable/verify.py "固定版程序的完整路径"` 可独立验证强制旧配置、各更新入口、启动 24 秒后的状态、轮询及实时流。单元测试可在 .NET 10 下执行 `dotnet test agent/PhoneBox.Agent.Tests --filter FullyQualifiedName~FixedReleaseTests`。
- 切换失败时脚本尝试恢复原程序和快捷方式。手动回退前先断开平板 USB，退出固定版。在 `%APPDATA%\PhoneBox\before-fixed-时间戳` 查看 previous.txt 记录的旧路径。将 Desktop.lnk、Startup.lnk、Programs.lnk 中存在的文件分别放回桌面、启动目录和开始菜单程序目录，文件名恢复为 PhoneBox.lnk。仅需恢复旧配置时再还原 config.json，避免丢失后续设置。旧版可再次更新平板，连接 USB 前请检查设置。

### Fixed.2 安全修补（2026-12-23）

本次保持电脑端 0.10.20 和原固定 APK（0.11.6），仅回移 [GHSA-wfq2-6pcj-grmg](https://github.com/ersinkoc/phonebox/security/advisories/GHSA-wfq2-6pcj-grmg) 对应的上游 0.11.8 修复（上游提交 `989be18f`）。Windows/Linux 本地监听器检查发起连接的账户，权限确认与手机状态只接受通过 USB 或配对 Wi-Fi 密钥校验的请求。不改变已有配对或更新策略。该版本不是完整 0.11.8：其他安全公告（例如初次接入 USB 手机的信任管理）未合并，手机 APK 也未升级。实际使用前应仅连接可信设备；如需完整安全更新，须另行评估 0.11.8 或更新版本的兼容性。

测试：`dotnet test agent/PhoneBox.Agent.Tests --filter "FullyQualifiedName~LocalPeerTests|FullyQualifiedName~PhonePresenceGateTests|FullyQualifiedName~FixedReleaseTests"`，以及 `stable/verify.py` 在独立端口与临时配置上验证固定功能。
