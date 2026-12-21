# Windows 发布、安装与自更新

本文档对应 `dev/package_release.ps1`、`framework/updater/`、`tools/{release_tool,installer,updater,launcher,common}`。
主 UI 仍是 NSH TSX（`ui/`），安装器 / 更新助手 / 启动器为 Zig + Win32 原生程序；除 NSH 运行时与既有 C 依赖外无额外运行时。

## 安装布局

每用户安装根默认 `%LOCALAPPDATA%\Programs\NEO-FGO`（安装器可 `--dir` 指定）：

```text
<root>\
  NEO · FGO.exe            启动器（Win32 GUI）
  NEO · FGO UI.exe         NSH 界面（由 nsh package 生成的运行器改名）
  nsh\                     NSH bundle、资源、图标与 capabilities.json
  bin\                     automation-server / automation-mcp / automation-updater + DLL
  assets\ocr\              PP-OCRv4 模型与 onnxruntime.dll
  games\fgo\               游戏包（game.json / templates / cards / tables / flows / strategies\dist / features / types）
  version.json             {"version":"x.y.z","build":N}
  install.json             安装/更新后的版本与根目录记录
  LICENSE / README.txt / THIRD_PARTY_NOTICES.md
```

- 数据目录 = 安装根（exe 同目录）：`ui_settings.json`、`notify.json`、`formations.json`、`logs\`、`debug\`、`features\`、`updates\` 都在这里；旧 `%LOCALAPPDATA%\automation\` / 清单 `legacyDataDirs` 启动时 copy-if-missing 迁移。
- 快捷方式 `NEO · FGO.lnk` 指向 `<root>\NEO · FGO.exe`（开始菜单；`--desktop` 另加桌面）。卸载项写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\NEO-FGO`。
- 安装版 `nsh\capabilities.json` 的 `process.execute` 只保留可执行名（`automation-server.exe`），不携带开发机绝对路径；安装版后端由启动器负责拉起，UI 探测 `127.0.0.1:60715` 可达后 attach，不走被 capability 限制的 spawn。

### 启动器 `NEO · FGO.exe`

启动器位于安装根；它探测 `127.0.0.1:60715`：
- 不可达则隐藏启动 `<root>\bin\automation-server.exe -addr 127.0.0.1:60715 -game <root>\games\fgo`，等待端口就绪（约 8s 上限）；
- 随后 ShellExecute `<root>\NEO · FGO UI.exe`（cwd = 根目录）。
- 后端已在运行则直接复用（多开只开 UI）。

## 签名与清单

- 更新清单 `latest.json` + 原始 64 字节 Ed25519 签名 `latest.json.sig`；公钥硬编码在 `framework/updater/config.zig`，必须与本地 `keys/update.pub` 一致（`keys/` 已 gitignore，**勿提交 `update.secret`**）。
- 首次生成密钥：`zig-out\bin\automation-release-tool.exe keygen keys`；把 `keys/update.pub`（32B 原始 hex）同步到 `config.zig` 的 `update_pubkey`。
- 清单字段：`version`、`build`、`notes`（`{ "zh-CN": "..." }`）、`full`（`url/size/sha256`），可选 `deltas`（`{ "<from-version>": { url/size/sha256 } }`）。包内 URL 相对 `latest.json` 解析为绝对地址。
- 默认清单 URL 为 GitHub Releases latest 资源；也可设 `AUTOMATION_UPDATE_URL`。只允许 `https://` 或回环 `http://127.0.0.1|localhost`（本地测试用）。
- 包格式 `NFPKG01`：32B 头 + 文件索引（路径 + 大小 + SHA-256）+ 单条 XZ 流；安装包 exe = 安装器 stub + payload + 56B `NEOFPKG1` footer（offset/len/sha256）。

## 发布打包

前置：已生成 flow JS（`bun dev/build_flows.ts`）与特征/资源包（`zig build build-features build-asset-packs`）；脚本在缺少时告警。

```powershell
# 从当前工作树构建 ReleaseFast 并生成全量包、安装包、签名清单（产物在 release/v<Ver>/，已 gitignore）
pwsh -NoProfile -File dev/package_release.ps1 -Version 0.2.0 -Build 2 -Notes "更新说明"

# 同时为历史版本生成增量包（增量包只含变化/新增文件 + remove.txt）
pwsh -NoProfile -File dev/package_release.ps1 -Version 0.2.1 -Build 3 `
  -Previous "0.2.0=release/v0.2.0/pkg-0.2.0-full.nfpkg"

# 跳过编译（直接使用 zig-out\bin 现有产物）
pwsh -NoProfile -File dev/package_release.ps1 -SkipBuild -Version 0.2.1 -Build 3
```

- 脚本以 `--prefix` 把 ReleaseFast 产物装到临时目录，不覆盖正在使用的 `zig-out\bin`；`nsh package --target windows --app-version <Ver> --build <Build>` 生成 UI 运行器与 `nsh\`（改名 `NEO · FGO UI.exe`）；`zig-out\bin\automation-launcher.exe` 改名 `NEO · FGO.exe`。
- 产物：`latest.json`、`latest.json.sig`、`pkg-<Ver>-full.nfpkg`、`NEO-FGO-Setup-<Ver>.exe`、可选 `pkg-<Ver>-delta-<Prev>.nfpkg`，以及 `files-<Ver>.json` / `report-<Ver>.json`（文件清单与体积/哈希报告）。
- 把 manifest/sig、full/delta 包和 Setup exe 上传到同一 GitHub Release 的资源即可被应用内更新读取。
- 单文件 `release_tool` 子命令：`keygen/sign/pack/unpack/make-installer/version`。

## 安装与卸载

安装器 `NEO-FGO-Setup-<Ver>.exe`（Win32 GUI，也支持静默）：

```powershell
NEO-FGO-Setup-0.2.0.exe --silent --dir "D:\Apps\NEO-FGO" --no-launch
# 选项：--no-shortcuts / --desktop / --no-launch
```

- 安装前校验 footer 与 payload SHA-256，失败不解压并退出非 0；停止安装根下旧进程，清理旧程序文件/目录（保留用户数据），再解压、写 `install.json`、快捷方式与卸载注册表项，可选启动启动器。
- 静默/错误日志：`%LOCALAPPDATA%\NEO-FGO-install.log`。
- 卸载入口（设置→应用 或 `bin\automation-updater.exe --uninstall`）：结束安装根进程、删快捷方式与注册表项、删除程序目录/文件/`updates\`，保留用户数据（JSON、`logs\`、`debug\`、`features\`）；`--purge` 连同安装根整体删除。更新助手会先复制到 `%TEMP%` 再执行，避免自锁。

## 应用内更新流程

UI：设置 → 关于与更新（`UpdateSettings.tsx` + `updater.ts`）；后端 REST（协议 v3，`framework/updater/http_routes.zig`）：

| 路由 | 作用 |
|---|---|
| `GET /api/update/status` | 拉取状态机与进度（仅内存，不自动联网） |
| `POST /api/update/check` | 下载并验签 `latest.json` / `.sig`，比对版本与当前安装 |
| `POST /api/update/download` | 启动/续传下载（优先当前版本对应的 delta；HTTP Range 续传） |
| `POST /api/update/cancel` | 取消下载并保留 partial 供下次续传 |
| `POST /api/update/apply` | 校验 ready 包并交给更新助手应用 |

- 下载完成后校验清单与包哈希，解压到 `<root>\updates\stage\<ver>`，写 `updates\plan-<ver>.json`，spawn `bin\automation-updater.exe --apply-update <plan> --quiet`，后端约 700ms 后退出。
- 更新助手复制自身到 `%TEMP%\neo-fgo-updater-<pid>.exe --from-temp`，停止安装根进程，备份旧文件到 `updates\backup\<job>`，按 full（先移走全部旧程序文件/目录）或 delta（只替换变化文件 + `remove.txt` 删除列表）应用，写 `install.json` 与 `updates\last_status.json`，清理 backup/stage，成功后 ShellExecute `NEO · FGO.exe` 重启启动器。
- 应用失败会删除本次已写入文件、恢复 backup，写失败状态（`last_update_ok=false` / `last_update_error`）并重启旧版本；安装版 UI 启动约 2.5s 后自动静默检查更新，发现新版本弹 toast，可在设置页查看进度/下载/安装/取消/重试。
- 本地联调：启动一个支持 Range 的静态文件服务指向 `release/v<Ver>/`，设置 `AUTOMATION_UPDATE_URL=http://127.0.0.1:<port>/latest.json` 后运行安装版 `NEO · FGO.exe` 即可走完整真实链路。
