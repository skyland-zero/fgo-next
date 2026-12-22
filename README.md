# NEO · FGO

开源、原生轻量的 **Fate/Grand Order（国服）** 桌面自动化工具，基于图像识别与模拟点击，开箱即用。

**纯外部辅助**：仅通过截图识别界面并模拟常规触控，**不读取游戏内存、不修改任何游戏文件或数据**。

- [下载最新版本（GitHub Releases）](https://github.com/skyland-zero/neo-fgo/releases/latest)（当前为 `0.0.0-dev.*` 开发预览版）
- 文档：[架构说明](docs/architecture.md) · [发布与更新](docs/release.md) · [MCP 调试](docs/mcp.md)

## 为什么足够轻量

区别于常见的 Python / Electron / WebView 方案，整个客户端从后端到启动器、安装器与 UI 全部为原生构建：

| 维度 | 说明与实测体量（`v0.0.0-dev.1`） |
|---|---|
| **零重型运行时** | 不依赖 Python、Node.js、Electron、WebView2、JVM 或全量 OpenCV |
| **原生后端** | Zig `0.17.1` 原生编译，仅搭配 `stb`、LuaJIT（`flow_lua.dll`）与裁剪静态 OpenCV shim（`core`+`imgproc`）；`bin/` 合计约 **13 MB** |
| **原生桌面 UI** | NSH（Rust / Win32）按需裁剪构建，UI 运行器约 **32 MB**；启动器、安装器与更新助手均为 Zig + Win32 原生程序 |
| **按需懒加载** | 模板、OCR（首次识别才初始化 ORT 会话）与图鉴资源懒加载；二进制索引包（`AGPAK01 v2`）常驻仅百 KB 级索引、单图按需读盘；帧缓冲复用，线程栈限 1 MB |
| **精简安装包** | 标准安装包 **`190.5 MB`**（`1,846` 文件，解压约 **`256 MB`**，已含模板、OCR 与从者全阶段卡面）；带全量礼装卡面版约 **`265 MB`** |

## 核心功能

- **战斗与周回**：自动刷本（`auto` 全自动最优 / `smart` 状态感知 / `classic` 固定技能顺序 / 仅智能选卡；支持极限速刷与稳健高难）、主线 / 自由关推进、幕间副本、强化任务、冠位戴冠战。
  - *持续完善（骨架）*：0 AP 自由本多章连清、通用活动流程、白纸化地球日常、梦火续杯 / 羁绊轮换。
- **日常与养成**：登录游戏、每日任务全流程调度、整理礼物盒、御主任务栏与每周任务领取、召唤任务、种树存体力、无限池 / 活动奖池、强化从者、技能 / 追加技能升级、搓丸子 / 概念礼装强化（另含魔力棱镜商店白名单骨架）。
- **盘点与编队**：全面盘点（背包 + 保管室）、概念礼装盘点（只读）、读取游戏编队、自动补齐礼装、安全仓库整理（白名单保护）；可视化编队管理（1–9 用户编队 + 智能编队槽、热门预设、御主礼装、1–10 整套文件导入导出，支持切换编队展示的灵基阶段 / 灵衣卡面）。
- **图鉴与首页看板**：内置 **476 名从者**多阶段灵基与 **137 个官方中文灵衣名**，支持筛选、页内虚拟化分页浏览、双缓冲无闪烁大图预览（虚化氛围底），可设为编队展示与首页破框看板卡面（点击放大）。**礼装完整卡面**（5★ `386` / 4★ `1,977` / 3★ `237`，共 **2,600 张**、`360×615` 原比例 WebP，不含 1/2★）作为可选扩展包（合计 `74.3 MB`），可在应用内按星级勾选下载（默认 5★+4★，下载即生效且后续更新保留）。
- **设备、监控与通知**：MuMu 模拟器 12 高速抓帧通道与 USB / 无线 ADB 真机、实时预览、定时排程、性能监控历史、飞书通知与长连接远程查看。
- **应用内自更新**：基于 Ed25519 签名清单（`latest.json` + `.sig`），支持增量包、HTTP Range 断点续传、SHA-256 校验与失败自动回滚。

## 快速使用（Windows x64）

1. 前往 [GitHub Releases](https://github.com/skyland-zero/neo-fgo/releases/latest) 下载安装包（二选一）：
   - `NEO-FGO-Setup-<Ver>.exe`（约 **`190.5 MB`**）：**标准完整安装包**（推荐；后续可在「图鉴 → 礼装」按星级补下载礼装卡面）
   - `NEO-FGO-Setup-<Ver>-with-ce.exe`（约 **`265 MB`**）：**带礼装卡面完整安装包**（内置全部 5/4/3★ 礼装卡面，离线即看）
2. 双击安装器按向导安装（默认 `%LOCALAPPDATA%\Programs\NEO-FGO`，支持静默参数 `--silent --dir ...`）。
3. 启动 **MuMu 模拟器 12**（推荐，需 MuMuManager ≥ `6.3.2.0`，设备列表选择 `mumu:<序号>`）或连接开启 USB / 无线调试的 Android 真机。

> 全部配置、编队、日志、库存与已下载扩展包均保存在安装根目录（便携式）；常规更新与卸载默认保留用户数据。

## 免责声明

- 本项目仅供个人学习与技术交流使用。
- 工具仅在外部通过图像识别与模拟点击交互，不侵入游戏进程或篡改数据；但使用任何第三方自动化工具仍存在违反游戏服务条款的风险，请自行评估并承担相应后果。
- 如涉及素材版权问题，请联系仓库维护者处理；第三方声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 开发者说明

### 架构

通用内核（`framework/`，游戏无关）+ 游戏包（`games/fgo/`）+ NSH TSX 前端（`ui/`），全部任务与战斗策略使用 LuaJIT（`games/fgo/<task>/`、`shared/`、`battle/`），构建期合成 `dist/*.lua` 后支持 step 边界热重载：

```text
NSH TSX UI（ui/）
  │ HTTP REST / SSE / WebSocket（可选 X-Api-Token）
  ▼
automation-server / automation-mcp（games/fgo/host/，薄组合根）
  ├─ Framework（framework/，游戏无关）
  │    Engine/Context、Device、Vision/OCR、LuaJIT FlowRuntime、Notify、Updater、Protocol v3
  │    Extension：game_pack + capability/event/status 注册表 + GameHost
  └─ Game Pack（games/fgo/）
       game.json / core / native / templates / tables / cards / shared / battle / <task> / features
```

- 默认端口：正式 `http://127.0.0.1:60715`（被占用自动顺延），开发/回放 `http://127.0.0.1:60716`。
- 协议 **v3**（`protocol_version = 3`）：`GET /api/game` 返回能力与事件目录，`GET /api/status` 返回核心状态 + `game:{id,state}`，SSE `/api/events` 支持 `Last-Event-ID` 补发，WebSocket `/ws/ui` 支持通用 `invoke`。

### 从源码运行与打包

环境：Zig `0.17.1`、NSH CLI。

```powershell
pwsh -NoProfile -File start.ps1                # 一键启动前后端（自动复用已有后端）

zig build -Doptimize=ReleaseFast               # 构建 automation-server / automation-mcp
zig build build-lua -- all                     # 构建全部 Lua 任务产物（dist/*.lua + *.json）
zig build sync-ui-tasks                        # 同步 UI 任务目录（Mock 元数据）
nsh run ui                                     # 启动界面
pwsh -File dev/smoke.ps1                       # 开发实例(60716)冒烟检查

# 本地发布双安装包与签名清单（详见 docs/release.md）
pwsh -NoProfile -File dev/package_release.ps1 -Version 0.0.0-dev.1 -Build 1
```

CI 发布流水线见 [.github/workflows/release.yml](.github/workflows/release.yml)：推送 `v*` tag 或手动触发即可产出双安装包、礼装扩展包与 Ed25519 签名清单并发布到 GitHub Release。

## 参考项目

| 项目 | 许可证 | 说明 |
|---|---|---|
| [ok-wuthering-waves（ok-ww）](https://github.com/ok-oldking/ok-wuthering-waves) | AGPL-3.0 | 模板预热、主从协同评分（`main_carry`）、README 组织方式（仅借鉴思路，未拷贝代码/资源） |
| [ok-script](https://github.com/ok-oldking/ok-script) | Apache-2.0 + Commons Clause | 稳定窗等待、有界 worker 池、识别缓存、MCP run 管理与 skill 组织思路（仅借鉴思路，未拷贝代码） |
| FGO-py | AGPL-3.0 | 界面判定、选卡打分、回合策略、助战、选关导航、键位表与阈值 |
| MaaFgo | AGPL-3.0 | 助战筛选顺序、任务功能矩阵、部分模板与图鉴数据来源 |
| MaaFramework | LGPL-3.0 | 分层与识别接口设计参考（不依赖其运行时） |
| BBChannel | 闭源（仅 README） | 功能行为参考 |
| fgo-davinci-workshop（达芬奇工房） | MIT | 国服工作流参考（不引入 Tauri / Python 运行时） |

> 上述仓库外参考克隆均保持只读，不进入构建；拷贝第三方代码或资源前均按许可证要求确认并登记。

## 资产与许可证

- FGO 模板、表格与卡图位于 `games/fgo/`（含已入库的 `cards/`、`templates/servant_card_cn/`、`templates/equip_card_cn/` 及离线生成的 `features/*.bin`）；顶层 `assets/ocr/` 仅存放共享 OCR 模型与 ONNX Runtime。
- 本项目按 **AGPL-3.0** 开源（[LICENSE](LICENSE)）；第三方组件与游戏素材声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)，模板逐文件来源见 [games/fgo/templates/README.md](games/fgo/templates/README.md)。
