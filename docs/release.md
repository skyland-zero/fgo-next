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
  bin\                     automation-server / automation-updater + DLL
  assets\ocr\              PP-OCRv4 模型与 onnxruntime.dll
  games\fgo\               游戏包（game.json / templates / tables / flows / strategies\dist / features / types）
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
- 清单字段：`version`、`build`、`notes`（`{ "zh-CN": "..." }`）、`full`（`url/size/sha256`），可选 `deltas`（`{ "<from-version>": { url/size/sha256 } }`）与可选 `asset_packs`（`[{ id, file, url, size, sha256, count }]`，供应用内按需下载扩展资源包）。包内 URL 相对 `latest.json` 解析为绝对地址。
- 默认清单 URL 为 GitHub Releases latest 资源；也可设 `AUTOMATION_UPDATE_URL`。只允许 `https://` 或回环 `http://127.0.0.1|localhost`（本地测试用）。
- 包格式 `NFPKG01`：32B 头 + 文件索引（路径 + 大小 + SHA-256）+ 单条 XZ 流；安装包 exe = 安装器 stub + payload + 56B `NEOFPKG1` footer（offset/len/sha256）。

## 发布打包

前置：已生成 Lua 任务产物（`zig build build-lua -- all`）与特征/资源包：
```powershell
zig build -Doptimize=ReleaseFast build-features build-asset-packs
zig-out\bin\automation-build-features.exe          # 增量；--full 全量重建 7 个特征包
zig-out\bin\automation-build-asset-packs.exe       # 增量；--full 全量重编码
zig build build-lua -- all
zig build sync-ui-tasks -- --check
```
`package_release.ps1` 会强校验 9 个必需的 `features\*.bin`（缺包直接失败），并对运行期模板走白名单：只复制根目录 PNG 与运行时用到的静态模板目录；`games\fgo\cards\` 与源目录 `servant_card_cn` / `servant_command_cn` / `servant_face` / `servant_face_cn` / `equipfaces_cn` / `mystic_codes_cn` / `NarrowFigures` / `EquipFaces\team` / `EquipFaces\list` / `map\atlas` / `equip_card_cn` 不进入安装包。`dev/package_portable.ps1` 使用同一份模板白名单与必需特征包校验。

| 运行期资产 | 发布形态 | 说明 |
|---|---|---|
| `servant_face_cn` 源图 | `features\servant_face_coarse.bin` + `servant_eye_strip_68x28.bin`（raw RGB 无损）+ `servant_scan_fine.bin` + `servant_scan_coarse.bin` + `catalog_images.bin` 的 `face/<stem>`（JPEG q92 4:4:4） | 眼部特征、无损眼带裁剪、列表扫描预计算与助战头像模板（`/api/fgo/catalog/image?kind=servant` 同步回查 `face/<stem>`，不再重复打 `servant/<id>`） |
| `equipfaces_cn` 源图 | `features\equipfaces_cn_48x20.bin` + `catalog_images.bin` 的 `equip/<id>`（JPEG q92 4:4:4） | 编队槽特征包 + 助战礼装模板 |
| `EquipFaces/list` 源图 | `features\equipfaces_list_48x20.bin` + `catalog_images.bin` 的 `equip_list/<stem>`（原样 PNG 无损） | 1,248 张 8-bit 调色板 PNG 无损入包（保留 `tRNS`；供 `task_scan` 特征与全图复核，砍掉 1,248 个散装文件） |
| `map/atlas` 源图 | `catalog_images.bin` 的 `map_atlas/<stem>`（JPEG q92 4:4:4） | 22 张章节地图相机定位底图（纯 RGB，无透明通道），替代 13.8 MiB 源 PNG |
| `mystic_codes_cn` 源图 | `catalog_images.bin` 的 `mystic_code/<stem>`（PNG 原样无损） | 御主礼装目录 `has_icon` 与 `/api/catalog/image?kind=mystic_code`；战斗识别用 `mystic_codes/` 原图仍走白名单 |
| `NarrowFigures` 源图 | `features\narrow_figures_48x20.bin` | 从者槽与技能列表特征 |
| `servant_card_cn` 源图 | `features\servant_cards_extra.bin`（WebP） | 全灵基卡面展示图 |
| `games\fgo\cards` 源图 | `catalog_images.bin` 的 `servant_card/<id>`（WebP） | 默认卡面展示图 |
| 其他运行期模板 | 白名单原图（`servant/`、`mystic_codes/`、`map/`、`EquipFaces/礼装类别筛选项/`、小 UI 模板等） | 这些原图入 bin 不省体积，直接保留源 PNG |

2026-12-22 白名单打包实测（`face`/`equip`/`map_atlas` 为 JPEG q92 4:4:4、`equip_list` 为无损原样 PNG、`servant_eye_strip_68x28.bin` 为无损 `raw_rgb`、移除重复 `servant/<id>` 与 `automation-mcp.exe`、开启 `-Dstrip=true`、UI 移除 `Editor` 并使用 `nsh` 自编裁剪 runner）：暂存树 1,845 文件 / 255.7 MiB（其中 `templates` 33.5 MiB / 1,714 文件、`features` 147.2 MiB / 9 个 bin、`bin` 12.9 MiB、`NEO · FGO UI.exe` 31.97 MiB），XZ 全量包 189.4 MiB、Setup exe 190.3 MiB；安装后 1,846 文件 / 255.72 MiB（含 `install.json`）。此前含 `EquipFaces/list` 散装与 `Editor` 版为 3,094 文件 / 261.04 MiB / Setup 192.2 MiB，`q85` 4:2:0 版为 263.9 MiB / Setup 195.2 MiB，更早整目录携带为 652.9 MiB / 17,424 文件。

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
- 礼装卡面扩展包（可选，不含 1/2 星）：
  - `games/fgo/templates/equip_card_cn/<r>/`（WebP 360×615 q65，保持源图 512×875 比例，已入库跟踪）；仅在国服新增礼装或需刷新时运行 `bun games/fgo/tools/fetch_equip_cards.ts`（CN 源抓取，`9408380` 走 JP 同路径兜底）。
  - `zig-out\bin\automation-build-asset-packs.exe --equip-cards-only` 生成 `games/fgo/features/equip_cards_{5,4,3}.bin` 与 `equip_cards_manifest.json`（每包内嵌 `__meta__` JSON，支持离线显示名称/图鉴号/分类）。
  - `package_release.ps1` 默认同时输出 **完整安装包**（`NEO-FGO-Setup-<Ver>.exe` / `pkg-<Ver>-full.nfpkg`，不含礼装卡面）和 **完整安装包（带礼装卡面）**（`NEO-FGO-Setup-<Ver>-with-ce.exe` / `pkg-<Ver>-full-with-ce.nfpkg`），并将 `equip_cards_{5,4,3}.bin` 写入 `latest.json` 的 `asset_packs` 供应用内「卡面欣赏 → 礼装」按星级下载（默认勾选 5/4 星；落盘 `<安装目录>\features\`，热生效且后续更新/普通卸载保留）。跳过礼装扩展包可加 `-SkipCePacks`。
- 产物：`latest.json`、`latest.json.sig`、`pkg-<Ver>-full.nfpkg`、`NEO-FGO-Setup-<Ver>.exe`、`pkg-<Ver>-full-with-ce.nfpkg`、`NEO-FGO-Setup-<Ver>-with-ce.exe`、`equip_cards_{5,4,3}.bin`、可选 `pkg-<Ver>-delta-<Prev>.nfpkg`，以及 `files-<Ver>.json` / `report-<Ver>.json`（文件清单与体积/哈希报告）。
- 把 manifest/sig、full/delta 包、Setup exe（含 `-with-ce`）和 `equip_cards_{5,4,3}.bin` 上传到同一 GitHub Release 的资源即可被应用内更新与礼装卡面下载读取。
- 单文件 `release_tool` 子命令：`keygen/sign/pack/unpack/make-installer/version`。

## CI 发布流水线与版本规范

工作流位于 `.github/workflows/release.yml`（Windows x64）：

- **版本规范（SemVer 2.0，与 `manifest.zig` 对齐）**：
  - 仓库基线版本（`ui/nsh.json`、`build.zig.zon`、`framework/protocol/api.zig`）：`0.0.0-dev`。
  - 开发期发布 tag 建议递增：`v0.0.0-dev.1` → `v0.0.0-dev.2` → …（手动触发留空版本号时默认生成 `0.0.0-dev.<run_number>`）；后续首个正式版再切到 `v0.1.0`（SemVer 自动满足 `0.0.0-dev < 0.0.0-dev.1 < 0.0.0-dev.2 < 0.1.0`）。
  - 避免反复覆盖同一个 `v0.0.0-dev` tag（否则会破坏历史版本对比与增量包 `deltas` 键名）。
- **前置 Secret**：在 GitHub 仓库 `Settings → Secrets and variables → Actions` 配置 `UPDATE_SIGNING_KEY_B64`，值为本地 `keys\update.secret` 的 Base64：
  ```powershell
  [Convert]::ToBase64String([IO.File]::ReadAllBytes('keys\update.secret'))
  ```
- **Prerelease 与 `/releases/latest`**：GitHub 的 `/releases/latest/download/latest.json` 会跳过 `prerelease: true` 的 Release。在首个正式版发布前，若希望应用内自动更新与礼装扩展包下载直接可用，发布 `v0.0.0-dev.*` 时保持 `prerelease=false`（流水线默认如此，且手动触发可按需切换）。
- **触发方式**：
  - 推送 tag：`git tag v0.0.0-dev.1 && git push origin v0.0.0-dev.1`
  - 或在 GitHub Actions 手动运行 `Release`（可选填 `version`、`notes`、`previous_tag`、`refresh_ce_cards`、`skip_ce_packs`）。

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
