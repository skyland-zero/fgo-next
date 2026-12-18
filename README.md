# fgo-next

FGO 国服自动化：**Zig 后端**（`fgo-server`）+ **NSH TSX 前端**。

> 这是新工程，当前进展（2026-12-13）：骨架 + D1 ADB 通道 + D2 MuMu 高速通道 +
> Phase 2 preview 任务闭环均已落地实机验证；识别与任务逻辑继续按 `PLAN.md` 分阶段移植进来。
> 详细进度与验证证据见 `PLAN.md` 第 4 节「进度记录」。

## 架构

```
┌────────────────────────────┐   命令面 HTTP REST    ┌────────────────────────────┐
│ NSH TSX UI（ui/）           │ ───────────────────► │ Zig fgo-server（framework/） │
│  process.spawn 拉起后端      │   事件面 SSE 长连接   │  engine / core / vision /   │
│  fetch + 流式解析            │ ◄────────────────── │  device / ocr               │
└────────────────────────────┘   截图 HTTP 拉取       └──────────────┬─────────────┘
                                                                     │ ADB / MuMu FFI
                                                                   模拟器/真机
```

## 端口（已定版）

| 用途 | 地址 |
|---|---|
| 正式后端 | `http://127.0.0.1:60715` |
| 开发/回放后端 | `http://127.0.0.1:60716` |

60715 含生日 0715（6|0715）。该号落在 Windows 临时端口段（49152–65535）内，
启动时有小概率被系统临时占用撞上——`main.zig` 做了 **60715→60724 顺序顺延**
兜底并在日志打印实际端口；手动模式用 `-addr` 显式指定即可。

## 快速开始

后端（本机已装 Zig 0.16.0)：

```powershell
zig build            # 构建 zig-out/bin/fgo-server.exe
zig build test       # 跑骨架自测试
zig build run -- -addr 127.0.0.1:60715 -templates games/fgo/templates -ocr assets/ocr
```

前端（本机已装 NSH 0.9.0)：

```powershell
nsh run ui           # 开发运行（TSX 热更新）
```

一条龙冒烟：

```powershell
pwsh -File dev/smoke.ps1   # 构建 → 起开发实例(60716) → 打 /api/version、/api/status、SSE 首帧
```

## 通信协议摘要（全文见 PLAN.md）

- 命令面：HTTP REST，（`framework/protocol/api.zig` ↔ `ui/src/types.ts` 镜像）：
  `GET /api/status`、`/api/version`、`/api/devices`、`/api/tasks`、
  `POST /api/device/connect`、`/api/tasks/start`、`/api/tasks/stop`、
  `GET /api/screenshot`、`POST /api/admin/reload`。
- 事件面：SSE 长连接 `GET /api/events`，`id` 为事件序号，带 `Last-Event-ID`
  可断线补发；心跳每 5 秒一帧 `: hb` 注释。
- 鉴权：可选请求头 `X-Fgo-Token`（后端 `-token` 参数非空时生效）。

已实现：version / status / devices（MuMu 高速条目 + 真 adb 枚举）/
device/connect（warmup 验通、空 serial 自动选优先级最高设备）/
screenshot（JPEG 预览帧）/ tasks/start·stop（preview 实时预览在跑）/
admin/reload（模板缓存热重载）/ events（事件枢纽 + Last-Event-ID 补发 + 心跳）。
其余任务（farm 等）仍待 Phase 3+，见 `PLAN.md` 阶段表与 `docs/device-connection.md`。

## 连接设备

**MuMu 模拟器（推荐）**：装好并启动 MuMu（12/v5+ 均可）后，设备列表里会出现
`mumu:<序号>` 条目，走模拟器专用高速通道（截图/点击不经 adb，帧率远高于 ADB）。
MuMuManager 版本需 ≥ 6.3.2.0 才支持高速通道的输入，不足时条目会标注"高速通道不可用"，
请改选同一设备的 ADB 条目（`127.0.0.1:<端口>`）；找不到安装位置时可用环境变量
`FGO_MUMU_PATH` 指向 MuMu 安装根目录。同一台 MuMu 会同时出现高速与 ADB 两个入口，
排障时互换使用。

**真机（USB）**：手机开 USB 调试，用数据线连接；首次连接在手机上点"允许 USB 调试"。
列表里状态为 `unauthorized` 即缺这一步，点允许后重新刷新设备列表。

**真机（WiFi）**：在系统设置走无线调试配对，或先用 USB 连上后执行 `adb tcpip 5555`
再拔线；后端只枚举已出现的 `ip:port` 序列号，不做配对自动化。

**坐标说明**：点击坐标以截图实际像素为准（横屏游戏按横屏尺寸换算），这是旧版实测过的坑，
无需手动设置分辨率。

## 参考项目

本项目主要参考以下五个项目（只读参考，不进入构建、不要改动）：

| 项目 | 本地参考克隆 | 许可证 | 主要参考内容 |
|---|---|---|---|
| FGO-py | `..\fgo-refs\FGO-py` | AGPL-3.0 | 界面判定（`fgoDetect`）、选卡打分、ClassicTurn/Turn 回合策略、助战 `chooseFriend`、选关导航（`reishift`/`goto`）、键位表、阈值常量出处、生成表数据源（`places`/`servantdata`） |
| MaaFgo | `..\fgo-refs\MaaFgo` | AGPL-3.0 | 助战筛选（`SupportAction` 条件与执行顺序）、`servant_list.json`、头像/礼装模板资源来源、36 项任务功能矩阵对照 |
| MaaFramework | `..\fgo-refs\MaaFramework` | LGPL-3.0 | 图像识别自动化的 Pipeline 低代码协议、TemplateMatch/OCR 接口设计参考（**本项目不依赖其运行时**，Zig 自实现，仅借鉴协议思想） |
| BBChannel | `..\fgo-refs\BBChannel` | 闭源（仓库仅 README） | 功能行为参考：操作序列 JSON、多页面、条件选卡、搓丸子/抽友情池/无限池/邮箱整理等功能与流程；详见 BBChannel 公开功能说明 |
| 达芬奇工房（DaVinci） | `..\fgo-refs\fgo-davinci-workshop` | MIT（继承上游 Mash） | 国服增强工作流：`cn_chapter_clear`（0 AP 14 章 178 关首通连清 + 已清跳过 + 首通台账）、`cn_nav` 立体地图切层寻路、羁绊/种火/日常/活动 `cn_*` 状态机；对照 `free-quest`/`story-push`/`navigate` 等待办 |

参考克隆位于仓库外的临时目录 `D:\Coding\fgo-refs\`，可随时删除后用浅克隆重建：

```powershell
git clone --depth 1 https://github.com/xlxyvergil/MaaFgo.git D:\Coding\fgo-refs\MaaFgo
git clone --depth 1 https://github.com/hgjazhgj/FGO-py.git D:\Coding\fgo-refs\FGO-py
git clone --depth 1 https://github.com/MaaXYZ/MaaFramework.git D:\Coding\fgo-refs\MaaFramework
git clone --depth 1 https://github.com/xiaoruanmm/FGOautomation-BBchannel-.git D:\Coding\fgo-refs\BBChannel
git clone --depth 1 https://github.com/leonzhou19940810/fgo-davinci-workshop.git D:\Coding\fgo-refs\fgo-davinci-workshop
```

许可证注意：FGO-py 与 MaaFgo 为 AGPL-3.0——参考其逻辑、常量与数据表时须留意开源义务，
源自 MaaFgo 资源包的模板（头像/礼装/宝具）已登记，
再往 `games/fgo/`（模板/卡图等游戏资源）或 `assets/` 拷贝新资源前先确认来源与授权意图。BBChannel 为闭源软件，
只参考功能与流程，不获取其分发包做逆向之外的其他用途。
达芬奇工房为 MIT（继承上游 Mash 的 MIT），拷贝其代码仍须保留原版权声明；
只参考国服工作流逻辑，不引入 Tauri/Python CV 运行时。

## 资产（assets）

FGO 模板图在 `games\fgo\templates\`，立绘卡图在 `games\fgo\cards\`，资源抓取产物在 `games\fgo\assets\`；`assets\` 仅保留通用 OCR 模型与运行时（`assets\ocr\`）。路径参数指向本地目录（见上方 `zig build run` 示例），打包时再拷贝进 `dist/`。细节见 `assets.README.md`。
