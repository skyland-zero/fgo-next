# AGENTS.md — automation 工程指南

> 本文件给后续接手的 AI agent 与开发者：先读这里，再读 `PLAN.md`
> （定版方案与阶段进度），最后按任务需要查参考项目。

## 项目概览

- **定位**：通用游戏自动化内核（`framework/`，游戏无关）+ 游戏包（当前 FGO 国服，`games/fgo/`）+ NSH TSX 前端（`ui/`）。
  后端入口为 `automation-server` / `automation-mcp`（位于 `games/fgo/host/`）。
- **现状**：能力注册表/协议 v2 迁移完成（2026-12-18），详见 `docs/architecture.md` 与 `PLAN.md` 第 4 节进度记录。

## 参考项目（只读，位于仓库外 `D:\Coding\fgo-refs\`）

| 路径 | 上游 | 许可证 | 读它干什么 |
|---|---|---|---|
| `../fgo-refs/FGO-py` | github.com/hgjazhgj/FGO-py | AGPL-3.0 | Phase 3-4 移植源：`fgoDetect` 判定、选卡打分、`ClassicTurn`/`Turn` 策略、`chooseFriend`、选关导航、键位表、Recognizer 阈值；模板坐标系 1280×720 的出处 |
| `../fgo-refs/MaaFgo` | github.com/xlxyvergil/MaaFgo | AGPL-3.0 | 助战筛选 `SupportAction` 的条件与执行顺序、`agent/custom/servant_list.json`、36 项任务功能矩阵；其仓库内的 BBChannel 战斗核心（`bbcdll/`）可看集成方式 |
| `../fgo-refs/MaaFramework` | github.com/MaaXYZ/MaaFramework | LGPL-3.0 | Pipeline 低代码协议与识别接口设计参考。本项目**不链接、不依赖**它，Zig 自实现，仅借鉴协议思想 |
| `../fgo-refs/BBChannel` | github.com/xiaoruanmm/FGOautomation-BBchannel- | 闭源，仅 README | 功能行为参考（操作序列 JSON、多页面、高级选卡条件、搓丸子/友情池/无限池/邮箱整理）。 |
| `../fgo-refs/fgo-davinci-workshop` | github.com/leonzhou19940810/fgo-davinci-workshop | MIT（继承上游 Mash 的 MIT） | 国服增强工作流参考：`cn_chapter_clear`（0 AP 14 章 178 关首通连清、已清章节跳过、首通台账）、`cn_nav` 立体地图切层寻路、羁绊/种火/日常/活动 `cn_*` 状态机；Rust 编排 + Python CV 识别的分层方式。只参考流程，不引入 Tauri/Python 运行时 |
| `../fgo-refs/zig-quickjs-ng` | github.com/mitchellh/zig-quickjs-ng | MIT | QuickJS-ng 的 Zig 绑定/Build 封装参考（不引入依赖、不替换我们自己的 `flow_quickjs.dll` + C bridge）：Value 生命周期约定、Promise/job queue 抽干、compile-only 校验、cfunc/class 封装。其 Zig 0.14 构建 API 与旧 quickjs-ng commit 与当前 0.17.1 不兼容，仅作实现参考 |

纪律：

1. 参考克隆**只读**：不要在里面改代码、不要把它们提交进本仓库（它们在仓库外）。
2. 删除后按 `README.md`「参考项目」节的 clone 命令重建（`--depth 1` 即可）。
3. **许可证红线**：FGO-py / MaaFgo 为 AGPL-3.0。参考逻辑、常量、数据表没有问题，
   但直接拷贝其代码或资源文件（尤其 MaaFgo 的图像模板资源包）进入对应游戏包资源目录
   （如 `games/fgo/templates/`、`games/fgo/cards/`、`games/fgo/assets/`）前，必须先确认来源并在提交说明里写明。
4. BBChannel 为闭源分发软件：只参考公开的功能说明与流程，不做逆向分发包之外的事。
5. 达芬奇工房（fgo-davinci-workshop）为 MIT（继承上游 Mash），拷贝其代码仍须保留原版权声明；
   只参考国服工作流逻辑，不引入 Tauri/Python CV 运行时。

## 目录地图

```
framework/root.zig              模块根：聚合导出通用领域与扩展层（不导出任何游戏模块）
framework/extension/            registry.zig（Capability/Event/Status/Context/Lifecycle 注册表）、host.zig（GameHost 门面）
framework/host.zig              通用 host 辅助：参数/清单解析、game pack 应用、shrinkStdIoStack
framework/app_paths.zig         数据目录 %LOCALAPPDATA%\automation\ + legacy 目录迁移
framework/protocol/             api.zig（DTO/路由常量，协议 v2）、http_server.zig、http_extension.zig、sse.zig、ui_ws.zig、mcp.zig、mcp_extension.zig
framework/engine/               engine.zig（通用状态/扩展注册表/事件）、context.zig（通用 Context/CancelToken + user_data）、task_registry.zig、game_pack.zig
framework/device/               device.zig + device_adb / device_mumu / device_mumu_win / device_replay
framework/vision/               vision.zig、templates.zig、ocr.zig、ort.zig、ort_c_api.zig、stb.zig、jpeg.zig、png.zig、opencv_shim.zig
framework/notify/               notify.zig（字符串事件 kind）、notify_feishu.zig、feishu_ws.zig
framework/flow/                 QuickJS 流程运行时：vm、runner、registry、manifest、native_registry、quickjs_bridge.c、types_gen.zig
games/fgo/core/                 FGO 逻辑：detect/turn/battle/task_*/tables/formations/battle_tests + team.zig（TeamProfile/TaskState 上下文扩展）
games/fgo/native/               module.zig（install 组合根）、runtime.zig（状态/HUD/能力/事件/生命周期）、tasks、task_defs、http_routes、mcp_tools
games/fgo/host/                 server_main.zig / mcp_main.zig（automation-server / automation-mcp 薄组合根）
games/fgo/{game.json,templates,cards,tables,assets,flows,types}/
games/demo_game/                第二游戏包（TSX-only 示例，game.json + templates + flows）
assets/                         仅共享 OCR 模型与运行时（assets/ocr）
third_party/                    vendored 单头文件/DLL/quickjs（清单见其 README）
ui/                             NSH 应用：App.tsx + src/api.ts + src/types.ts（Status.game / capability invoke / X-Api-Token）
dev/smoke.ps1                   一条龙冒烟
```

## 开发调试：优先用 MCP

> **调试纪律（2026-12-13 用户定版）**：加/调自动化任务时，开发调试一律走 `automation-mcp`，
> 不要手敲 `adb exec-out screencap` 再肉眼比对，也不要为看分数临时写探针脚本。
> 工具清单、参数与客户端配置见 `docs/mcp.md`，OpenCode 示例见 `dev/mcp-config.json`。

- 调试时不要让 `automation-mcp` 与 `automation-server` 同时连同一台设备（两边各持一个 Engine，会争抢截图）。
- 先 `connect_device` → `screenshot(inline=true)` 看图，再 `match` 量分数/看 `center_x/y`，
  用 `match_any` 复现任务分支，最后 `start_task` → `events` 看日志 → `stop_task`。
- 阈值语义：SQDIFF_NORMED **分数越低越像**，`score <= threshold` 才命中；
  召唤按钮用 0.05（付费按钮对免费模板的误匹配约 0.10，必须拒绝）。
- 有偿石只能显式 `paid_story: true`；幂等场景先确认免费按钮确实不存在再跳过。

## 构建与验证

> **单元测试纪律（2026-12-13 用户定版）**：除非用户明确指定要跑单元测试，否则不要主动运行单元测试（`zig build test`）；日常验证只做编译即可。

```powershell
zig build -Doptimize=ReleaseFast           # 全量构建 automation-server.exe 与 automation-mcp.exe（工具链 zig 0.17.1）
zig build flow-types                        # 生成 games/fgo/types/fgo.d.ts（核心契约 + 游戏类型片段）
zig build test -Doptimize=ReleaseFast       # 单测（仅在用户明确指定时运行）
zig build run -- -addr 127.0.0.1:60715 -game games/fgo
pwsh -File dev/smoke.ps1                    # 开发实例(60716)冒烟：version/status/tasks/SSE
```

> **开发期 ReleaseFast 纪律（2026-12-18 用户定版）**：本地调试/启动 `automation-mcp` / `automation-server`
> 一律用 **ReleaseFast**，不用 Debug。流程/策略脚本基本都用 TS 写，改脚本走热重载
> （`bun dev/build_flows.ts` → MCP `reload_flows`；`bun dev/build_strategies.ts` → `reload_strategies`），
> 无需为每次改动重编 exe；只有改 Zig/C 代码才重编，`dev-mcp`/`dev-server` 单目标 ReleaseFast 只编一个 exe 省时。

```powershell
pwsh -NoProfile -File dev/devbuild.ps1 -Target mcp       # 只编 automation-mcp（ReleaseFast，MCP 调试验证用）
pwsh -NoProfile -File dev/devbuild.ps1 -Target server    # 只编 automation-server（ReleaseFast，HTTP/SSE 验证用）
pwsh -NoProfile -File dev/devbuild.ps1 -Target mcp -Watch # 保存 Zig 源码自动重建
pwsh -NoProfile -File dev/devbuild.ps1 -Target perf      # 性能测试：ReleaseFast 全量 + perf-bench
pwsh -NoProfile -File dev/devbuild.ps1 -Target release   # 发布：ReleaseFast 全量
```

dev 单目标构建输出与正式 exe **同名**（均为 ReleaseFast），会覆盖 `zig-out\bin` 下的文件；
TS 流程/策略改动不重编 exe，打包后走热重载即可（见 `docs/flows.md`、`docs/battle-strategies.md`）。
`stb` DLL 只在首次/换机器时编译（约 42s），之后走缓存，不影响增量重编。

```powershell
cd ui
nsh check                                   # 类型检查
nsh test                                    # 无头测试
nsh build App.tsx                           # 打包字节码验证
nsh run .                                   # 开发运行（热更新）
```

## 通信契约（已定版，别轻易改）

- 地址：正式 `127.0.0.1:60715`，开发/回放 `127.0.0.1:60716`（60715 在 Windows
  临时端口段内，启动有顺延兜底；`-addr` 可改，UI 自定义地址在设置里）。
- 协议 v2：`protocol_version = 2`；`GET /api/game` 返回能力/事件目录；
  `Status` 为通用核心字段 + `game:{id,state}`；WS `invoke` 调用命名能力；reload 返回 `game` 扩展对象。
- 命令面 HTTP REST（路由表见 `PLAN.md` 3.1），错误统一 `{"error":"..."}`，
  鉴权头 `X-Api-Token`（后端 `-token` 非空时生效，REST/SSE/WS 通用）。
- 数据目录 `%LOCALAPPDATA%\automation\`；旧目录由 `game.json` 的 `legacyDataDirs` 一次性迁移。
- **框架边界纪律**：`framework/` 禁止出现任何 FGO/游戏专属字段、任务 id、模板名或游戏文档路径；
  游戏状态/命令/事件/预载/流程类型片段全部经 `GameHost` 注册或 `game.json` 声明。`framework/` 不 import `fgo_game`。
- 模块名按历史约定保持 `fgo_next` / `fgo_game`；命名清理覆盖 exe/DLL/头/环境变量/URL/数据目录/UI/脚本/文档。
- 事件面 SSE：`GET /api/events`，`id` = 事件序号（环形缓冲 512），
  断线带 `Last-Event-ID` 补发；`frame` 事件带 `seq`，截图走 `GET /api/screenshot`
  拉取并按 seq 去重、~4fps 节流、Blob URL 及时 revoke。
- DTO 只许**附加**新字段/新类型，不许改名改语义；`framework/protocol/api.zig` 与 `ui/src/types.ts`
  必须同步修改并互相对拍。

## Zig 0.16 踩坑清单（已验证，别重蹈）

- 互斥锁用 `std.Io.Mutex`（`.init`），加锁走 `lockUncancelable(io)`；
  `std.Thread.Mutex` 已不存在。
- 睡眠用 `io.sleep(.fromSeconds(1), .awake)`；`std.Thread.sleep` 已移除。
- 时钟：`std.Io.Timestamp.now(io, .real).toSeconds()`；
  年份格式化用无符号数（有符号 `{d:0>4}` 会打出 `+2026`）。
- SSE 三级缓冲刷序：`body.writer.flush()`（排空成 chunk 帧到协议缓冲）
  → `body.flush()`（协议缓冲到 socket）。少一级则数据留在缓冲里发不出去。
- `main` 签名是 `pub fn main(init: std.process.Init) !void`，
  参数从 `init.minimal.args.toSlice(init.arena.allocator())` 取，`init.io` 是现成的 Io。
- 子进程捕获用 `std.process.run(alloc, io, .{ .argv = ..., .timeout = ... })`，
  返回 stdout/stderr/term；超时构造是 `.{ .duration = .{ .raw = .fromSeconds(n), .clock = .awake } }`
  （Clock.Duration 与 Io.Duration 是两个类型）。gzip 解压用
  `std.compress.flate.Decompress.init(&reader, .gzip, &window)` + `allocRemaining`。
- 读环境变量用 `std.c.getenv`（进程级 Environ 只在 Init 里）；测试 io 是 `std.testing.io`；
  0.16 的 testing 没有 expectStringContains，用 `std.mem.indexOf(...) != null`。
- stb_image_write 没有 jpg_to_mem，JPEG 入内存须用 `stbi_write_jpg_to_func` 回调收集；
  Module 链 libc 是字段赋值 `mod.link_libc = true`（无 linkLibC() 方法）。
- Windows 动态加载别指望 std.DynLib（0.16 在 Windows 是 compileError）：自声明
  `extern "kernel32" fn LoadLibraryExW/GetProcAddress/...` 即可，Zig 自动链 kernel32。
  Toolhelp 进程快照同样无现成绑定（见 device_mumu_win.zig 的自声明区）。
- 加载中的第三方 DLL 会往 stdout 打日志（如 MuMu 的 external_renderer_ipc），
  经 `zig build test` 跑门控真机测试时可能污染 runner 协议行看似失败——直跑 test.exe 以 "All N tests passed" 为准。
- 0.16 std.mem 没有 sortBy，实例数少时手写插入排序最干脆；Clock 枚举无 `.monotonic`，用 `.awake`。
- `std.Io.Dir.openDir` 默认 `.iterate = false`，不显式开则 iterate 直接罢工；
  且 Windows 下 Entry.kind 不可靠，判文件/目录用扩展名 + 试开目录，别信 kind。
- OpenCV 的 `cv::minMaxLoc` 在结果矩阵含 NaN（窗口能量 0 的 0/0）时会漏掉真实
  最小值：取最优位置须手写扫描跳过 NaN/Inf（`third_party/opencv-shim/shim.cpp` 已这么做）。
  裁剪静态构建须加 `-DOPENCV_PYTHON_SKIP_DETECTION=ON`，否则 5.1 的 Python 检测宏报错。
- 新建线程统一 `.stack_size = 1024 * 1024`（1 MB）：Zig 默认 16 MB，Windows 上经
  `NtCreateThreadEx` 整段提交，每线程实测占 16 MB 私有提交（2026-12-17 内存优化）。
  游戏 host 入口还会把 start.zig 提供的 `std.Io.Threaded`（`init.io`）的
  `stack_size` 降为 1 MB，并把 `async_limit`/`concurrent_limit` 限为 2（默认 CPU-1
  会按需常驻多个 worker），否则 std 异步 worker 仍按默认 16 MB/大量常驻。

## 编码与移植纪律

- **单元测试纪律（2026-12-13 用户定版）**：除非用户明确指定要跑单元测试，否则不要跑单元测试（不主动执行 `zig build test`）。
- 移植期阈值/矩形常量**逐字平移**，禁止顺手"优化"；每移植一个文件跑对应测试译本（按上述单元测试纪律，仅在用户指定跑单测时执行）。
  **来源纠正（2026-12-13）**：常量与语义以 FGO-py（detect 判定/选卡/策略/键位/阈值）、
  MaaFgo（助战筛选/任务矩阵）、MaaFramework（识别与控制器接口形状）为准；
- **点击纪律（2026-12-13 用户定版）**：全项目禁止写死坐标点击；所有点击必须识别驱动
  （模板命中中心 / 已识别矩形中心 / OCR 列与区域中心），且点击前须有识别证据
  （预设失败回退、fail-closed）。FGO-py KEYMAP 点位仅作矩形来源，见 `docs/best-practices.md` 第 3 节。
- **识别纪律（2026-12-18 用户定版）**：**优先模板匹配，谨慎使用 OCR**。
  - **静态 UI（标题/按钮/弹窗文案/标签/提示横幅等固定外观）一律用带 alpha mask 的模板/特征识别**，禁止对静态 UI 使用 OCR，也禁止「模板优先 + OCR 兜底」双路径；OCR 失败兜底不得再用于静态元素。
  - **只有动态内容才用 OCR**：HP/NP/等级/数值/COST/计数、从者与敌方名字、列表行标题与进度、详情面板等随游戏状态变化的文本。
  - 文字类模板必须做 **mask**：只保留字芯（或字芯+深色描边）、其余透明（alpha>127 为掩膜），避免背景变化/扫光/渐变导致漏识别；多外观状态用多模板，不靠放宽阈值。
  - 新模板须用实拍正/负样本对拍分数后启用（正样本跨背景/动画帧稳定低于阈值，负样本远离阈值），模板缺失/异常 fail-closed。
- 不引入全量 OpenCV / YOLO / MaaFramework 运行时（决策见 `PLAN.md` 第 1 节）；
  例外是裁剪 OpenCV shim（`third_party/opencv-shim/`，core+imgproc 静态单 DLL、动态加载）：
  模板匹配/缩放/裁剪的唯一运行时实现，DLL 缺失 fail-closed，无纯 Zig 匹配回退。
- 帧缓冲复用不逐帧分配；模板懒加载；mask 目标格式为 bitset；ORT 会话限线程数。
- **内存纪律（2026-12-17）**：OCR 走懒加载（`Engine.initOcr` 只记目录，首次 OCR 才建 ORT 会话）；`Matcher.prepareTemplate` 建立 prepared 后释放重复 raw（直接读 `.rgb` 的模板须 `TemplateStore.loadPinned`）；MuMu 抓帧不经设备内部全帧 buf，raw 倒置帧走 shim `ocv_resize_flipped` 合并缩放+翻转。
- 新依赖入场规则：优先 vendored 单头文件 C 库，新增前先量编译时间基线。
- **风格参考**：`.agents/skills/zig-tiger-style`（TigerBeetle 风格，Apache-2.0）作为编码风格参考，不是硬规则。
  项目例外：允许 vendored 依赖与预编译 DLL；探针/工具脚本沿用现有 `.mjs` / `.ps1`；
  不主动跑单测（见上；仅用户明确指定时执行）；100 列上限与命名规范按现有代码风格执行，不强制重构。

## 阶段状态（以 PLAN.md 进度记录为准）

- ✅ Phase 1 骨架（2026-12-13）
- ✅ D1 ADB 设备通道（2026-12-13）：枚举/RawWithGzip 截图/AdbShell 输入/connect 真路由/截图端点，实机验证通过。方案与里程碑见 `docs/device-connection.md`。
- ✅ D2 MuMu 高速通道（2026-12-13）：nemu FFI（自声明 kernel32 加载，std.DynLib 在 Windows 不可用）+ 键码映射 + 版本门槛，实机验证通过。
- ✅ Phase 2 preview 闭环（2026-12-13）：任务启停接真 + 捕获线程 + SSE 事件枢纽（补发/心跳）+ 模板 reload 计数，实机验证通过。
- ✅ 功能骨架（2026-12-13）：任务注册表 22 条 + core 占位模块 + 引擎注册表分发，对照见 `docs/feature-matrix.md`。
- ✅ 模板匹配（2026-12-13，2026-12-17 清理）：裁剪 OpenCV shim 为生产唯一实现（默认 `-Dopencv=true` 随 exe 安装，缺失 fail-closed，见 `third_party/opencv-shim/README.md`）；`framework/vision/vision.zig` 只保留图像/模板数据结构与调用辅助，纯 Zig 模板匹配实现与基准已移除。
- ✅ OCR 集成（2026-12-13，Phase 6 提前）：`framework/vision/ort.zig` 动态加载 onnxruntime.dll 1.17.x + PP-OCRv4 fp32 det/rec 全管线（rec 默认线程/det 4 线程，基准见 `dev/bench_ocr.zig`）；engine `initOcr` 接线 `-ocr`，缺失降级 NullOcr。Context 的 OCRInt/OCRText 随 Phase 3 core 移植接入。
- ✅ Phase 3 切片 1 地基（2026-12-13）：`TemplateStore.load/loadImage/names`（stb_image 解码、alpha mask、区服覆盖、稳定指针缓存）+ `vision.fit/resize`（1280×720 Catmull-Rom）+ 完整 `core.Context`（Refresh/Match/MatchAny/OCR/WaitUntil 等，语义按 FGO-py Detect 与 MaaContext 能力面）+ engine `createContext` 接线（共享取消令牌、日志与帧回调）。单测 81/82。
- ✅ Phase 3 切片 2 card（2026-12-13）：`core/card.zig` 移植 FGO-py `ClassicTurn.selectCard` 无宝具打分（60 排列全枚举、卡色/相性/暴击/封印/同组连锁/首卡加成逐字对拍），`Turn.evaluate` 带状态评分与 MaaFgo 补牌分层留 turn 切片。单测 87/88。
- ✅ Phase 3 切片 3+4 核心链路（2026-12-13）：`core/detect.zig` 全量感知（FGO-py 判定/卡牌/敌方/身份/死亡监视+识别驱动点击矩形）、`core/turn.zig`（ClassicTurn+Turn 状态分派与评分）、`core/battle.zig` 单场状态环、`core/task_farm.zig` 刷本主循环并接真 `startTaskOpts`（HTTP farm 选项解析）；`games/fgo/tables/servantdata.tsv` 生成与内嵌解析。单测全绿、ReleaseFast+smoke 通过。
- ✅ plan 执行 + 打法预设库（2026-12-13）：`core/plan.zig` 解析、`turn.PlanTurn` 执行、battle `.plan` 策略、farm 文件/预设接线；`games/fgo/tables/presets.json` 内置四类机制模板（safe/burst/np-loop/charge）。
- ✅ Phase 4 起手（2026-12-13）：截图任务（PNG 落盘）与关闭游戏接真；`core/support.zig` 助战筛选第一版（定向从者/模板定位/旗标兜底，farm 已接入）。
- ✅ 自动幕间副本（2026-12-13）：`core/detect_interlude.zig` + `core/task_interlude.zig` 全链落地（逐行识别/地图/纯剧情/限制编队/战斗复用 farm），模板取自 MaaFgo 并登记 AGPL；真机校准待 MuMu 空闲。
- ✅ 整理礼物盒（2026-12-13）：`core/task_mail.zig` 落地（MaaFgo 筛选/领取/满盒判定 + FGO-py 逐行徽标；`max_stack` 保持本项目「≤ 即领取」语义），模板取自 MaaFgo/FGO-py 并登记 AGPL；真机校准待 MuMu 空闲。
- ✅ 搓丸子/无限池连抽（2026-12-13）：`core/task_lottery.zig` 落地（MaaFgo `无限池.json` 识别 + FGO-py `lottery()` 连续 5 轮无变化停机），模板取自 MaaFgo 并登记 AGPL；真机校准待 MuMu 空闲。
- ✅ 无限池完整版（2026-12-13）：`core/task_infinity_pool.zig` 落地（自动进池/抽空重置/多箱循环，连抽复用 `task_lottery.drawLoop`），模板取自 MaaFgo 并登记 AGPL；真机校准待 MuMu 空闲。
- ✅ 构建从者库（2026-12-13）：`core/task_scan.zig` 完整落地从者 + 礼装（MaaFgo 8 列小图标/星级锚行相位/头像特征矩阵/礼装完整模板 CCOEFF 复核/滚动条到底判定），图鉴表 `games/fgo/tables/servantlist.tsv`、`games/fgo/tables/equiplist.tsv` 由 `dev/gen_*.ps1` 生成；礼装可选全部四五星或仅羁绊，真机校准待 MuMu 空闲。
- ✅ 强化类三任务（2026-12-13）：`core/task_enhance.zig` 落地 `enhance`（导航 + 头像定位 + 自动填充狗粮/突破循环）、`skill-up`（3 技能）、`append-skill`（5 追加技能 + 解放分支）；MaaFgo 硬编码点击改为模板命中中心/等级 ROI 派生点，素材不足/满级/全部完成停机；真机校准待 MuMu 空闲。
- ✅ 自动补齐礼装（2026-12-13）：`core/task_bond_fill.zig` 落地当前编队版最小闭环（编队确认页起步、只填空位、`replace_existing` 时卸下重配礼装、本地库存白名单 + 羁绊礼装优先、COST 复核后提交；不做 NarrowFigures 全量识别与联合束搜索）；礼装模板 `EquipFaces/list` 已入库，真机校准待 MuMu 空闲。
- ✅ 地图导航数据驱动（2026-12-13）：`places.zig`（内嵌 places.tsv）+ `nav_route.zig`（有界滚动/平移预算/停驻重试）+ `nav_atlas.zig`（atlas 反查相机）+ `navigate.zig`（entrance 模板逐级下钻 → 地图地点 → 关卡行 → 助战）；空目标保留旧 `quest_node_mark` 路径；Mictlan/Ordael 按 FGO-py 固定点序列接入（用户决定固定点可用）。真机阈值待校准。
- ⏭ 下一步：Phase 4 余项（每日任务由另一 agent 进行；story-push/free-quest 等仍为骨架）；礼装/技能等级助战筛选与具体 Boss 预设按证据补入。其余 Phase 0 探针（NSH 截图 Blob 刷新与 spawn 路径授权）待打包阶段处理。
- ⏳ D3 真机加固：连接指南已入 README；unauthorized/offline 实机验证需真手机配合（当前仅 MuMu 在连）。
