# automation

基于 Zig + NSH 的通用游戏自动化内核与游戏包示例：**Framework**（`framework/`，游戏无关）+
**FGO 游戏包**（`games/fgo/`）+ **NSH TSX 前端**（`ui/`）。

> 工程进展与验证证据见 `PLAN.md` 第 4 节「进度记录」，架构细节见 `docs/architecture.md`。

## 架构

```text
NSH TSX UI（ui/）
  │ HTTP REST / SSE / WebSocket（X-Api-Token）
  ▼
automation-server / automation-mcp（games/fgo/host/，薄组合根）
  ├─ Framework（framework/，游戏无关）
  │    通用 Engine/Context、Device、Vision/OCR、FlowRuntime、Notify、Protocol
  │    Extension：game_pack + capability/event/status 注册表 + GameHost + host runtime
  └─ Game Pack（games/fgo/）
       game.json 清单 / core 逻辑 / native runtime+扩展注册 / templates / tables / cards / flows / types
```

- 框架层不出现任何游戏字段、任务 id 或模板名；游戏通过 `GameHost` 注册任务、命名能力
  （capability）、事件 kind、状态 provider、上下文/生命周期回调与预载声明。
- 协议 v2：`GET /api/game` 返回能力与事件目录；`GET /api/status` 输出核心字段 +
  `game:{id,state}`；UI WS 通过通用 `invoke` 调用命名能力（如 `probe_ap`）。
- 数据目录：安装目录（exe 同目录，便携式）；旧的 `%LOCALAPPDATA%\automation\`、清单 `legacyDataDirs` 与旧 CWD 库存文件支持一次性 copy-if-missing 迁移。

## 端口（已定版）

| 用途 | 地址 |
|---|---|
| 正式后端 | `http://127.0.0.1:60715` |
| 开发/回放后端 | `http://127.0.0.1:60716` |

60715 落在 Windows 临时端口段内，启动时被占用会顺延尝试后续端口并在日志打印实际端口；
手动模式用 `-addr` 显式指定。

## 快速开始

后端（工具链 Zig 0.17.1）：

```powershell
zig build                                  # 构建 zig-out/bin/automation-server.exe 与 automation-mcp.exe
zig build flow-types                       # 重新生成 games/fgo/types/fgo.d.ts
zig build run -- -addr 127.0.0.1:60715 -game games/fgo
```

前端（NSH）：

```powershell
nsh run ui
```

一键在当前终端启动前后端（不弹新窗口；后端后台隐藏运行、前端在当前终端运行，退出前端会停掉本次启动的后端；后端已运行会自动复用；`-FrontendOnly` / `-BackendOnly` 可只启动一端，`-Build` 先编后端）：

```powershell
pwsh -NoProfile -File start.ps1
```

一条龙冒烟：

```powershell
pwsh -File dev/smoke.ps1
```

Windows 安装包与应用内更新：发布打包用 `pwsh -NoProfile -File dev/package_release.ps1`（生成全量/增量包、安装器与签名清单），安装布局、签名、更新/回滚与卸载机制见 [docs/release.md](docs/release.md)。

## 通信协议摘要（v2，全文见 docs/architecture.md 与 docs/mcp.md）

- 命令面 HTTP REST（`framework/protocol/api.zig` ↔ `ui/src/types.ts` 镜像）：
  `GET /api/version`、`/api/game`、`/api/status`、`/api/devices`、`/api/tasks`、
  `POST /api/device/connect`、`/api/tasks/start`、`/api/tasks/stop`、
  `GET /api/screenshot`、`POST /api/admin/reload`、通知与注册路由、游戏包扩展路由。
- 事件面 SSE：`GET /api/events`，`id` 为事件序号，带 `Last-Event-ID` 断线补发，心跳每 5 秒一帧。
- UI WebSocket：`/ws/ui`，hello `protocol=2`、`server="automation"`；核心命令外支持通用
  `{"cmd":"invoke","args":{"capability":"...","args":{}}}`。
- 鉴权：可选请求头 `X-Api-Token`（后端 `-token` 非空时生效，REST/SSE/WS 通用）。
- 游戏特定信息只走 `game` 对象/游戏注册的能力与事件，不进入框架 DTO。

## 连接设备

**MuMu 模拟器（推荐）**：启动 MuMu 后设备列表出现 `mumu:<序号>` 条目，走模拟器专用高速通道；
MuMuManager 版本需 ≥ 6.3.2.0；找不到安装位置时可用环境变量 `AUTOMATION_MUMU_PATH` 指向安装根目录。
同一台 MuMu 会同时出现高速与 ADB 两个入口。

**真机（USB/WiFi）**：开启 USB 调试或无线调试后连接；`unauthorized` 表示手机上未确认授权。

**坐标说明**：点击坐标以截图实际像素为准（横屏游戏按横屏尺寸换算），无需手动设置分辨率。

## 参考项目

以下项目仅作仓库外只读参考，不进入构建：

| 项目 | 本地参考克隆 | 许可证 | 主要参考内容 |
|---|---|---|---|
| FGO-py | `..\fgo-refs\FGO-py` | AGPL-3.0 | 界面判定、选卡打分、回合策略、助战、选关导航、键位表、阈值出处、表数据源 |
| MaaFgo | `..\fgo-refs\MaaFgo` | AGPL-3.0 | 助战筛选条件与执行顺序、任务功能矩阵、模板资源来源 |
| MaaFramework | `..\fgo-refs\MaaFramework` | LGPL-3.0 | 分层/Custom-Agent/资源覆盖设计参考（不依赖运行时） |
| BBChannel | `..\fgo-refs\BBChannel` | 闭源（README） | 功能行为参考 |
| 达芬奇工房 | `..\fgo-refs\fgo-davinci-workshop` | MIT | 国服增强工作流参考（不引入 Tauri/Python 运行时） |

参考克隆位于仓库外 `D:\Coding\fgo-refs\`，可删除后用 `--depth 1` 浅克隆重建。
FGO-py / MaaFgo 为 AGPL-3.0：拷贝资源/代码前须确认来源与许可并在提交说明与来源登记中写明；
BBChannel 仅参考公开说明；达芬奇工房为 MIT，拷贝代码保留版权声明。

## 资产

FGO 模板图在 `games\fgo\templates\`，立绘卡图在 `games\fgo\cards\`，资源抓取产物在 `games\fgo\assets\`；
顶层 `assets\` 仅保留共享 OCR 模型与运行时（`assets\ocr\`）。打包时再拷贝进 `dist/`。

## 许可证

本项目按 **AGPL-3.0** 开源（根目录 `LICENSE`）：仓库内嵌了从 MaaFgo / FGO-py（AGPL-3.0）
取得或派生的识别模板与数据表，公开分发需满足其 copyleft 要求，完整源码即本仓库。
第三方组件与 FGO 游戏素材的版权/许可说明见 `THIRD_PARTY_NOTICES.md`；
模板逐文件来源登记见 `games/fgo/templates/README.md`。
