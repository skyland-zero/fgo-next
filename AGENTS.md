# AGENTS.md — automation 工程指南

## 1. 项目定位与入口

- **定位**：通用游戏自动化内核（`framework/`，游戏无关）+ 游戏包（当前 FGO 国服，`games/fgo/`）+ NSH TSX 前端（`ui/`）。后端入口为 `automation-server` / `automation-mcp`（`games/fgo/host/`）。
- **基线**：协议 v3（`protocol_version = 3`，2026-12-19），工具链 Zig `0.17.1`。
- **阅读入口**：[PLAN.md](PLAN.md)（定版方案与历史进度）｜[docs/todo.md](docs/todo.md)（实机测试状态与 TODO 总表）｜[docs/architecture.md](docs/architecture.md)（架构与协议 v3）。

## 2. 硬规则（Must / Never）

- **调试（MCP 优先）**：加/调自动化任务一律走 `automation-mcp`（见 [docs/mcp.md](docs/mcp.md)、[dev/mcp-config.json](dev/mcp-config.json)），禁止手敲 `adb exec-out screencap` 肉眼比对或临时写探针脚本看分数。调试时禁止 `automation-mcp` 与 `automation-server` 同时连同一台设备（会争抢截图）。
- **操作安全**：有偿石仅在显式 `paid_story: true` 时允许；幂等场景先确认免费按钮确实不存在再跳过。
- **识别（模板优先，谨慎用 OCR）**：
  - `SQDIFF_NORMED` **分数越低越像**，`score <= threshold` 才命中（例如召唤按钮用 `0.05`，付费按钮对免费模板误匹配约 `0.10`）。
  - **静态 UI**（标题/按钮/弹窗文案/标签/提示横幅等固定外观）一律用模板/特征识别；禁止对静态 UI 使用 OCR，禁止「模板优先 + OCR 兜底」双路径。
  - **静态 UI 模板默认直接裁剪整块**：背景稳定（如纯色/渐变按钮、固定底栏、独立弹窗面板）、无滚动/动画/大范围透出/明显明暗变化的静态 UI，直接按实际显示区域裁剪一块（含其稳定背景）作为模板即可，**不需要 alpha mask / 字芯处理**；高度可贴边，宽度左右留少量余量避免误识别。
  - **动态内容**才用 OCR：HP/NP/等级/数值/COST/计数、从者与敌方名字、列表行标题与进度、详情面板等。
  - 仅当背景不稳定（底图/战场透出、半透明叠加、滚动、动画/扫光、多服务器/多版式或明暗配色变化）导致整块裁剪模板分数漂移时，才做 **mask**（只保留字芯/描边或稳定前景，alpha > 127 为掩膜）、多外观多模板或特征识别；不靠放宽阈值。新模板仍须用实拍正/负样本对拍后启用，缺失/异常 fail-closed。
  - **禁止全屏识别**：严禁对 1280×720 全屏做模板匹配或 OCR；所有 `ctx.match` / `matchAny` / `matchAll` / `waitFor` 与 `ctx.ocr` / `ocrLines` 必须显式传入局部 ROI（禁止省略 ROI 使用默认全屏，禁止定义或复用 `FULL_SCREEN`/`FULL` 之类全屏尺寸常量）。新界面先按实测位置给宽松局部 ROI，再逐步收窄。
- **点击**：全项目禁止写死坐标点击；所有点击必须识别驱动（模板命中中心 / 已识别矩形中心 / OCR 列与区域中心），点击前须有识别证据（预设失败回退、fail-closed）。FGO-py KEYMAP 仅作矩形来源（见 [docs/best-practices.md](docs/best-practices.md) 第 3 节）。
- **列表回顶（有滚动条）**：界面/列表/筛选面板右侧有滚动条时，回到顶部**统一拖动滚动条**（复用 `games/fgo/shared/scrollbar.lua` 的 `scroll_to_top`，按界面传入实测 `track_roi/top_tip_roi`），禁止用连续内容滑动回顶；仅当确认无滚动条（条目不足一屏）或滚动条识别失败时才允许少量回退滑动，且必须有上限。
- **UI 组件（`ui/`，nsh 优先）**：前端页面与表单优先使用 `nsh` / `nsh/base` 原生组件（完整清单以 `ui/.nsh/types/nsh/base.d.ts` 为准，如 `ToggleGroup`/`Toggle`、`Collapsible`、`NumberInput`、`Accordion`、`Select`、`Switch`、`Dialog`、`Tabs`、`Progress`）；**仅当 `nsh` 确实没有对应原语时**（如 `Card`/`Badge`/通用 `Separator`）才允许用 `View` + `Text` 自行实现。
- **语言与脚本**：仓库内禁止新增或保留手写 `.js` / `.mjs` / `.cjs` 源码文件。**工具、构建、打包、监控脚本一律用 Zig**：放 `dev/*.zig` 或 `games/<game>/tools/*.zig`，通过 `zig build <step> -- <args>` 或直接运行编译产物；不再新增 `.ts` 工具脚本。前端 UI 使用 `.tsx`（`nsh`）；任务与战斗编排脚本使用 LuaJIT（`games/fgo/<task>/*.lua`、`games/fgo/shared/*.lua`、`games/fgo/battle/*.lua`，构建期合成 `dist/<task>.lua`）。构建产物 `games/fgo/<task>/dist/` 与 `games/fgo/gen/` 不入库：克隆后运行 `zig build build-lua -- all` 与 `zig build sync-ui-tasks`（`start.ps1` 与 CI 会自动构建）。QuickJS/TS 流程与策略运行时已退役。
- **测试与构建**：
  - 本地开发**默认不主动运行单元测试**（`zig build test`），仅在用户明确指定时执行；日常验证只做编译（CI `.github/workflows/release-safe.yml` 照常运行）。
  - 本地调试/启动 `automation-mcp` / `automation-server` 一律用 **ReleaseFast**，不用 Debug。Lua 任务/共享模块/战斗脚本改动后运行 `zig build build-lua -- <task>`（或 `all`）即可在下一任务 step 边界热重载，无需重编 exe；仅改 Zig/C 才重编。
- **架构边界**：`framework/` 禁止出现任何 FGO/游戏专属字段、任务 id、模板名、游戏专属滚动条几何或游戏文档路径，且不 import `neo_fgo_game`。游戏状态/命令/事件/预载一律经 `GameHost` 注册或 `game.json` 声明。FGO 通用 Lua 编排积木统一放 `games/fgo/shared/`（`shared` 只能 require `shared`/`gen`，不能 require `battle`；`battle` 可 require `shared`/`gen`；任务可 require `shared`/`battle`/`gen`），Zig 侧滚动/缩放复用 `games/fgo/core/{scrollbar,list_scale}.zig` + `games/fgo/templates/scrollbar/thumb_{top,bottom}.png`。
- **运行时、内存与线程**：
  - 不引入全量 OpenCV / YOLO / MaaFramework 运行时（决策见 `PLAN.md` 第 1 节）；唯一例外是裁剪 OpenCV shim（`third_party/opencv-shim/`，core+imgproc 静态单 DLL、动态加载），作为模板匹配/缩放/裁剪唯一实现，DLL 缺失 fail-closed，无纯 Zig 匹配回退。
  - 帧缓冲复用不逐帧分配；模板与 OCR 懒加载（`Engine.initOcr` 只记目录，首次 OCR 才建 ORT 会话）；mask 目标格式为 bitset；ORT 会话限线程数。
  - `Matcher.prepareTemplate` 建立 prepared 后释放重复 raw（直接读 `.rgb` 的模板须 `TemplateStore.loadPinned`）；MuMu 抓帧不经设备内部全帧 buf，raw 倒置帧走 shim `ocv_resize_flipped` 合并缩放+翻转。
  - 新建线程统一 `.stack_size = 1024 * 1024`（1 MB；Zig 默认 16 MB 在 Windows 整段提交）；游戏 host 入口将 `init.io`（`std.Io.Threaded`）的 `stack_size` 降至 1 MB，`async_limit`/`concurrent_limit` 限为 2。
- **依赖与合规**：
  - 新依赖优先 vendored 单头文件 C 库，新增前先量编译时间基线。
  - 仓库外参考克隆 `D:\Coding\fgo-refs\` **只读**：禁止修改或提交进本仓库。
  - 直接拷贝第三方代码或资源（尤其 FGO-py / MaaFgo 模板入 `games/fgo/{templates,cards,assets}/`）前必须确认来源并记录到 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与提交说明。BBChannel 闭源，只参考公开说明与流程；fgo-davinci-workshop（MIT）拷贝须保留原版权声明，不引入 Tauri/Python 运行时。

## 3. 构建与调试速查

```powershell
# 单目标 ReleaseFast（推荐，输出与正式 exe 同名，会覆盖 zig-out\bin）
pwsh -NoProfile -File dev/devbuild.ps1 -Target mcp      # 可换 server / perf / release；加 -Watch 自动重建
zig build -Doptimize=ReleaseFast                        # 全量构建 automation-server.exe 与 automation-mcp.exe
zig build test -Doptimize=ReleaseFast                   # 单测（仅用户明确指定时运行）
zig build run -- -addr 127.0.0.1:60715 -game games/fgo
pwsh -File dev/smoke.ps1                                # 开发实例(60716)冒烟：version/status/tasks/SSE
pwsh -NoProfile -File start.ps1                         # 一键在当前终端启动前后端（不弹新窗口；可加 -BackendOnly/-FrontendOnly/-Build）

# Lua 任务构建/校验/热重载（无需重编 exe）
zig build fgo-lua-gen                                   # 生成 gen/tables/*.lua + gen/api.d.lua
zig build build-lua -- all                              # 构建全部任务 dist/<task>.{lua,json}
zig build build-lua -- <task> --check                   # 校验分层 require/meta.lua 不写文件
zig build sync-ui-tasks                                 # 从 dist JSON 同步 ui/src/taskCatalog.generated.ts
zig build lua-check -- --entry dev/lua/p3_check.lua     # 离线多模块逻辑校验
zig build lua-smoke -- --scan                           # 扫描已注册 Lua 任务 DTO

# 前端 UI
cd ui; nsh check; nsh test; nsh build App.tsx; nsh run .
```

- `stb` DLL 仅首次/换机器编译（约 42s），后续走缓存，不影响增量重编。
- MCP 常规链路：`connect_device` → `screenshot(inline=true)` → `match` / `match_any` → `start_task` → `events` → `stop_task`。详细流程按任务查阅 `.agents/skills/` 下的 `automation-build-env`、`automation-mcp-debug`、`automation-template-authoring`、`automation-task-testing`、`template-tool`。

## 4. 稳定契约（已定版，别轻易改）

- **地址与鉴权**：正式 `127.0.0.1:60715`（在 Windows 临时端口段内，启动有顺延兜底），开发/回放 `127.0.0.1:60716`；`-addr` 可改。HTTP REST（路由表见 `PLAN.md` 3.1）错误统一 `{"error":"..."}`，鉴权头 `X-Api-Token`（`-token` 非空时生效，REST/SSE/WS 通用）。
- **协议 v3**：`protocol_version = 3`（性能监控周期/阶段字段已泛化为 `CyclePerf` / `PhaseSample`）；`GET /api/game` 返回能力/事件目录；`Status` 为通用核心字段 + `game:{id,state}`；WS `invoke` 调用命名能力；reload 返回 `game` 扩展对象。
- **DTO**：只许**附加**新字段/新类型，不许改名改语义；`framework/protocol/api.zig` 与 `ui/src/types.ts` 必须同步修改并互相对拍。
- **SSE**：`GET /api/events`，`id` = 事件序号（环形缓冲 512），断线带 `Last-Event-ID` 补发；`frame` 带 `seq`，截图走 `GET /api/screenshot` 按 seq 去重、~4fps 节流、Blob URL 及时 revoke。
- **数据目录与模块名**：便携式数据目录 = 安装目录（exe 同目录），运行时配置、flow 数据、库存、日志与 debug 产物默认全部落在 exe 同目录；旧 `%LOCALAPPDATA%\automation\`、`game.json` 的 `legacyDataDirs` 与旧 CWD 库存文件启动时一次性 copy-if-missing 迁移。UI 设置由后端 `<安装目录>\ui_settings.json` 持久化（`GET/PUT /api/ui-settings`）。模块名统一为 `neo_fgo` / `neo_fgo_game`，对外产物/配置统一使用 `automation-*`。

## 5. 移植与代码风格

- **移植**：初版阈值/矩形常量**逐字平移**，禁止顺手“优化”；来源以 FGO-py（detect 判定/选卡/策略/键位/阈值）、MaaFgo（助战筛选/任务矩阵）、MaaFramework（识别与控制器接口形状）为准。上线/校准阶段以实拍正/负样本对拍为准。
- **风格参考**：`.agents/skills/zig-tiger-style`（Apache-2.0）仅供参考，非硬规则。项目例外：允许 vendored 依赖与预编译 DLL；本地不主动跑单测；100 列上限与命名规范按现有代码风格执行，不强制重构。

## 6. 目录地图与参考项目

```text
framework/root.zig               模块根：聚合导出通用领域与扩展层（不导出游戏模块）
framework/extension/             registry.zig（Capability/Event/Status/Context/Lifecycle）、host.zig（GameHost）
framework/host.zig               通用 host 辅助：参数/清单解析、game pack 应用、shrinkStdIoStack
framework/app_paths.zig          数据目录 <安装目录>\ + legacy 目录迁移
framework/env.zig                无 libc 跨平台环境变量读取（Windows 走 GetEnvironmentVariableW）
framework/protocol/              api.zig（协议 v3 DTO/路由）、http_server、http_extension、sse、ui_ws、mcp、mcp_extension
framework/engine/                engine、context（+ user_data）、task_registry、game_pack、perf_monitor、perf_store
framework/device/                device + device_adb / device_mumu / device_mumu_win / device_replay
framework/vision/                vision、templates、ocr、ort、ort_c_api、stb、jpeg、png、opencv_shim
framework/notify/                notify、notify_feishu、feishu_ws
framework/updater/               安装/自更新：package/manifest/config/core（独立 updater_core）+ service/http_routes（后端 /api/update/*）
framework/flow/                  LuaJIT 运行时：lua_vm、lua_lib、lua_bridge.c、native_registry（策略 VM 过渡期保留）
games/fgo/core/                  FGO 核心逻辑：detect/tables/formations/scrollbar/list_scale/lua_host/lua_engine + native 查询实现
games/fgo/{shared,battle,gen}/   通用 Lua 编排积木 / Lua 战斗引擎与策略 / 构建期生成表与 API 文档
games/fgo/<task>/                各 Lua 任务（meta.lua + init.lua + 局部模块 → dist/）
games/fgo/native/                module、runtime、tasks、task_defs、http_routes、mcp_tools
games/fgo/host/                  server_main.zig / mcp_main.zig（薄组合根）
games/fgo/{game.json,root.zig,templates,cards,tables,assets,tools}/
games/demo_game/                 第二游戏包（模板示例）
assets/                          仅共享 OCR 模型与运行时（assets/ocr）
third_party/                     vendored 单头文件/DLL（清单见其 README）
tools/                           通用工具（template_tool.{zig,ps1}）、release_tool.zig、installer/updater/launcher/common（原生 Win32 安装/更新/启动器）
ui/                              NSH 前端（App.tsx + src/api.ts + src/types.ts）
dev/                             通用开发脚本（devbuild.ps1、package_portable.ps1、package_release.ps1、sync_ui_tasks.zig、lua_check.zig、lua_task_smoke.zig、smoke.ps1、bench_ocr/perf、mcp-config.json）
.github/workflows/               release-safe.yml（push/PR 自动编译并跑单测）
LICENSE / THIRD_PARTY_NOTICES.md AGPL-3.0 许可证与第三方素材声明
```

参考克隆（只读，位于 `D:\Coding\fgo-refs\`；删除后按 `README.md`「参考项目」节 `--depth 1` 重建）：

| 路径 | 许可证 | 用途 |
|---|---|---|
| `../fgo-refs/FGO-py` | AGPL-3.0 | 判定、选卡打分、`ClassicTurn`/`Turn`、助战、选关导航、键位表、阈值；1280×720 坐标系出处 |
| `../fgo-refs/MaaFgo` | AGPL-3.0 | 助战筛选顺序、`servant_list.json`、任务矩阵；`bbcdll/` 集成参考 |
| `../fgo-refs/MaaFramework` | LGPL-3.0 | Pipeline 协议与识别接口设计参考（不链接、不依赖） |
| `../fgo-refs/BBChannel` | 闭源（仅 README） | 功能行为参考（操作序列 JSON、多页面、选卡条件、搓丸子/友情池/无限池/邮箱） |
| `../fgo-refs/fgo-davinci-workshop` | MIT | 国服工作流参考（`cn_chapter_clear`、`cn_nav`、日常/活动状态机） |

## 7. 项目特有踩坑（Zig 0.17.1 + 运行时）

通用 Zig 0.17 API 变更查 `.agents/skills/zig-0-17`；这里仅留本仓库高频坑：

- **并发 / 时间 / 入口**：互斥锁用 `std.Io.Mutex`（`lockUncancelable(io)`，`std.Thread.Mutex` 已无）；睡眠用 `io.sleep(.fromSeconds(1), .awake)`（`std.Thread.sleep` 已无）；时钟用 `std.Io.Timestamp.now(io, .real).toSeconds()`（年份用无符号避免 `+2026`），`Clock` 无 `.monotonic` 用 `.awake`；`main` 签名为 `pub fn main(init: std.process.Init) !void`（参数 `init.minimal.args.toSlice(init.arena.allocator())`，IO 用 `init.io`）。
- **子进程 / 解压 / 环境变量 / 测试**：`std.process.run` 超时构造 `.{ .duration = .{ .raw = .fromSeconds(n), .clock = .awake } }`；gzip 用 `std.compress.flate.Decompress.init(&reader, .gzip, &window)` + `allocRemaining`；环境变量走 `framework/env.zig`（`env.getAlloc`，避免 `std.c.getenv` / `-lc`）；测试 io 用 `std.testing.io`，`std.testing` 无 `expectStringContains`（用 `std.mem.indexOf`）；`std.mem` 无 `sortBy`（少元素手写插入排序）；`Module` 链 libc 用字段赋值 `mod.link_libc = true`。
- **SSE 三级刷序**：`body.writer.flush()`（排空成 chunk 帧到协议缓冲）→ `body.flush()`（协议缓冲到 socket），少一级数据会滞留。
- **stb / OpenCV**：JPEG 入内存用 `stbi_write_jpg_to_func` 回调；`cv::minMaxLoc` 在结果矩阵含 NaN（0/0）时会漏最小值，须手写扫描跳过 NaN/Inf（`third_party/opencv-shim/shim.cpp`）；裁剪静态构建须加 `-DOPENCV_PYTHON_SKIP_DETECTION=ON`。
- **Windows**：`std.DynLib` 在 Windows 仍是 `compileError`，自声明 `extern "kernel32" fn LoadLibraryExW/GetProcAddress/...`；Toolhelp 进程快照同理（见 `device_mumu_win.zig`）。`std.Io.Dir.openDir` 默认 `.iterate = false`，须显式开启；`Entry.kind` 不可靠，判文件/目录用扩展名 + 试开目录。
- **第三方 DLL 日志**：如 MuMu `external_renderer_ipc` 会向 stdout 打日志，经 `zig build test` 跑门控真机测试时可能污染 runner 协议行看似失败；直跑 `test.exe` 以 `"All N tests passed"` 为准。
