# automation 实施方案（定版）

> **2026-12-23 迁移提示**：本文件保留历史方案与进度记录；当前实现已迁移至 LuaJIT（`games/fgo/<task>/`、`shared/`、`battle/`），QuickJS/TS 流程与策略运行时已退役。最新迁移状态与验证见 [docs/lua-migration-plan.md](docs/lua-migration-plan.md)、[docs/flows.md](docs/flows.md)、[docs/architecture.md](docs/architecture.md)。

## 1. 定版决策

| 项 | 决定 | 理由 |
|---|---|---|
| 后端语言 | Zig（单可执行文件 `automation-server`） | 编译快（惰性编译、零依赖）；性能 C 级；无 GC、资源低 |
| 前端 | NSH TSX（`ui/`，nsh CLI 0.9.0） | 原生渲染，TSX 热更新零编译；不用 Electron |
| 通信 | HTTP 命令面 + SSE 事件面 + HTTP 截图拉取 |  DTO/路由；SSE 补发语义与长轮询游标一致但连接更干净 |
| 默认端口 | 60715（开发 60716） | 含生日 0715。60715 在 Windows 临时端口段内，启动做 60715→60724 顺延兜底 |
| 识别路线 | 模板匹配走裁剪 OpenCV shim（`third_party/opencv-shim/`，静态单 DLL 5.4 MB，动态加载；默认 `-Dopencv=true` 随 exe 安装，缺失 fail-closed）；OCR 走 PP-OCRv4+ORT；不用 YOLO 与全量 OpenCV | 2026-12-13 基准：裁剪 shim 与官方全量同性能、体积 −93%；2026-12-17 清理纯 Zig 模板匹配实现，生产只保留 OpenCV shim 单一路径（完整记录见 `docs/opencv-trim-integration.md`，操作手册见 `third_party/opencv-shim/README.md`）；自动化最佳实践归纳见 `docs/best-practices.md` |
| OCR | PP-OCRv4 经 ORT 的 C API（`@cImport` + 动态加载 dll），模型沿用 `assets/ocr/` | 与 Rust 方案用同一份 ORT dll，推理性能同级；det 后处理自写，rec-only 先行 |
| 设备通道 | ADB（screencap\|gzip + input）与 MuMu（nemu DLL FFI）双通道 | 协议统一 |
| 生成表 | TSV 数据文件 + `@embedFile`，启动解析 | 避开几千行常量数组的编译开销 |

## 2. 目录（骨架现状）

```
build.zig / build.zig.zon   构建：模块、-Dort 开关、test 步、dev-mcp/dev-server、flow-types
games/fgo/host/server_main.zig  automation-server 入口（参数/顺延监听/每连接一线程）
games/fgo/host/mcp_main.zig     automation-mcp 入口（stdio MCP，复用 Engine）
framework/protocol/api.zig      DTO + 路由常量（协议 v2，与 ui/src/types.ts 镜像）
framework/protocol/http_server.zig  命令面路由（真实响应 version/game/status/devices/tasks 等）
framework/protocol/sse.zig      事件面（环形缓冲 + Last-Event-ID 补发 + 心跳）
framework/extension/            能力/事件/状态/生命周期/LogObserver 注册表与 GameHost
framework/host.zig              host 通用辅助（game pack 解析、应用、shrinkStdIoStack）
framework/app_paths.zig         数据目录 %LOCALAPPDATA%\automation + legacy 目录迁移
framework/engine/engine.zig     通用状态机/扩展注册表/事件/帧缓存/策略重载
framework/engine/context.zig    通用 Context/CancelToken + user_data
framework/device/               Device 接口 + ADB/MuMu/Replay 实现
framework/vision/               vision/templates/ocr/ort/stb/opencv_shim/jpeg/png
games/fgo/core/                 FGO 逻辑层 + team.zig（编队画像上下文扩展）
games/fgo/native/               FGO native 任务/运行态/HTTP 与 MCP 扩展
games/fgo/templates/            FGO 模板图
games/fgo/tables/               生成表 TSV
games/fgo/flows/ games/fgo/types/  TS 流程与类型片段（flow_ext.d.ts）
third_party/                    vendored 的 stb/quickjs/ORT 头文件（见其 README）
ui/                             NSH 应用（协议 v2 前端）
dev/smoke.ps1                   一条龙冒烟
```

## 3. 通信协议

### 3.1 命令面（HTTP REST，冻结契约）

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/status` | 状态快照（核心字段 + `game:{id,state}`，兼启动探针） |
| GET | `/api/version` | `{"impl":"zig","protocol":2,"version":"0.1.0"}` 握手 |
| GET | `/api/game` | 游戏包元数据 `{id,displayName,capabilities,events}` |
| GET | `/api/devices` | 设备列表 |
| POST | `/api/device/connect` | `{"serial":""}` |
| GET | `/api/tasks` | 任务定义（UI 动态表单数据源） |
| POST | `/api/tasks/start` | `{"task_id":"farm","opts":{...}}` |
| POST | `/api/tasks/stop` | |
| GET | `/api/screenshot` | 最新帧 JPEG，响应头 `X-Frame-Seq` |
| POST | `/api/admin/reload` | `{"templates":true}`，清模板缓存（token 必填场景除外） |

DTO 字段名字段名按（snake_case）；错误统一 `{"error":"..."}`；
任务选项类型在 `text/number/bool/select` 之外新增 `textarea`（skills/support JSON）。

### 3.2 事件面（SSE）

```
id: 1042
event: log
data: {"kind":"log","time":"…Z","level":"info","message":"开始任务 刷本"}

id: 1043
event: frame
data: {"kind":"frame","seq":77,"time":"…"}

: hb
```

- `id` = 事件环形缓冲序号（512 条）；带 `Last-Event-ID` 重连补发；无游标连接从尾部开始并补一帧 `status`。
- 服务端实现：每条 SSE 连接一个线程，绑在事件枢纽的 Condvar 上游标拉取，慢客户端只堵自己。
- 截图拉取：收到 `frame` 事件后按 `seq` 去重，~4fps 节流，Blob URL 用完 revoke 旧的。

### 3.3 生命周期

1. UI 先探 `/api/status`：通 → attach 手动启动的后端（关 UI 续跑保留）；
2. 不通且开关开 → `process.spawn` 拉起 `automation-server.exe`（默认仓库 `zig-out/bin` 路径，可用 `AUTOMATION_BACKEND_EXE/AUTOMATION_REPO_ROOT/AUTOMATION_GAME_DIR` 覆盖），传 `-addr/-game`；绑定被占时后端顺延端口并在 stdout 打印 `[info] automation-server listening host:port`，UI 解析对齐；
3. spawn 模式 UI 退出连带杀后端。`process.execute` 精确路径授权问题在 Phase 0 验证，退路：不声明 capabilities 或手动启动模式。

## 4. 阶段与验收闸

| 阶段 | 内容 | 闸口 |
|---|---|---|
| 0 探针 | NSH：fetch/SSE 流消费/截图 Blob→Image/spawn/中文输入；Zig：MuMu 取帧、ADB 解码帧、ORT `@cImport` 跑通 rec 推理、Zig 0.16 http 流式响应确认 | 任一不过先换退路（长轮询回退、手动启动后端、ORT 手写函数表），不带病进全量。**状态：未动（骨架先行，探针项见下方进度记录）** |
| 1 骨架（✅ 已完成 2026-12-13） | DTO+路由桩、SSE 首帧、NSH parity 界面占位 | `zig build test` 全绿；smoke 脚本三碰通（实测结果见进度记录） |
| 2 识别链路 | 模板匹配/Fit 对齐基准、ADB 通道、preview 任务、模板热重载、Replay 喂帧 | 真实截图全模板扫描分数与基准一致 |
| 3 核心移植 | card（60 排列）→ detect 全套（常量逐字平移）→ turn/smart/battle → farm；生成表切 TSV | 移植现有单测全绿（合成画面整场战斗、真实截图判定） |
| 4 日常任务 | mail/daily/navigate/support/material | 对应单测移植全绿 |
| 5 MuMu 通道 | FFI 9 函数 + 进程路径定位（平移） | 真机 MuMu 截图+点击 |
| 6 OCR | rec-only（ORT）→ det 全帧后处理 |  |
| 7 切换打包 | 组装 `dist/`（NSH app + automation-server.exe + onnxruntime.dll + assets） | 双通道真机 farm 全程验收 |

### 进度记录

- **2026-12-13 骨架落地**（工程 `D:\Coding\neo-fgo`，已 `git init`，未提交）：
  - 环境确认：Zig 0.16.0、NSH 0.9.0（本机均已安装）。
  - 后端：`zig build` 通过，产物 `zig-out/bin/automation-server.exe`（约 2.07 MB）；
    `zig build test` 全绿（网地址解析、RFC3339 格式化、回放设备计数、取消令牌、卡牌占位等）。
  - 冒烟：`dev/smoke.ps1` 通过——`/api/version`、`/api/status`、`/api/tasks` 返回正常，
    SSE（`/api/events`）收到首帧 `id: 1 / event: status / data: {...}`。
    期间修掉一个真实 bug：SSE 数据卡在 `BodyWriter` 内层缓冲，正确刷序为
    `body.writer.flush()` → `body.flush()`，已修复并复测收到帧。
  - 端口兜底已实现：60715 被占用时顺序试探 60715–60724 并在日志打印实际端口。
  - 前端：`nsh check` 类型检查通过；`nsh test` 1 passed；`nsh build` 成功
    （bundle 2.9 KB JS / 6.9 KB 字节码）。
- **尚未做**（下一步 Phase 0 探针）：NSH 截图 Blob→Image 刷新、spawn 子进程的
  capabilities 路径授权验证、Zig 侧 MuMu DLL 取帧、ADB screencap 解码帧、
  ORT `@cImport` 跑通 rec 推理一张裁剪图。Phase 2 之后业务逻辑均未开始。
- **2026-12-13 设备连接方案**（未实施）：对照 MaaFramework 的控制器设计
  （`MaaDef.h` 方法优先级表、`MuMuPlayerExtras` 的 nemu 接口与键码映射、
  Win32Finder 的 MuMu 版本探测）
  写定 `docs/device-connection.md`（MuMu 高速通道 + ADB 真机/模拟器通道，
  D1 ADB → D2 MuMu → D3 真机加固）。其中纠正一处旧版隐患：MuMu 按键必须做
  Android→Linux 键码映射。
- **2026-12-13 D1 ADB 设备通道落地**（详见 `docs/device-connection.md`）：
  - `framework/device/device_adb.zig` 全实现：`adb devices` 枚举/解析（unauthorized/offline 状态透传）、
    RawWithGzip 截图（`screencap | gzip -1` + 标准库 flate 解压 + 「总长−4wh」定位像素）、
    AdbShell 输入（tap/swipe/key/text，空格→`%s`）、启停 App（monkey/force-stop，
    代码就绪未实机点验）；坐标基准只认截图实际尺寸（warmup 帧锁定，wm size 仅兜底）。
  - 探针结论：Zig 0.16 `std.process.run`（带 Io.Timeout 超时）与
    `std.compress.flate` gzip 解码均直接可用，miniz 无需 vendored。
  - `framework/vision/jpeg.zig`：vendored stb_image_write v1.19（无 jpg_to_mem，用 jpg_to_func 回调收集）。
  - `framework/engine/engine.zig` 设备状态机 + `http_server` 真路由：`/api/devices`、`/api/device/connect`
    （空 serial 自动选首个就绪设备，warmup 截图成功才算连上，错误翻译 unauthorized/offline）、
    `/api/screenshot`（无任务时现抓一帧刷新缓存，JPEG + `X-Frame-Seq` 头）。
  - 验证证据：`zig build`/`zig build test` 全绿（22 例，含新解析/解码/转义单测）；
    环境门控真机测试 `AUTOMATION_ADB_TEST=auto zig build test` 通过（对 MuMu ADB 口
    截图+tap+swipe+key+text）；`dev/smoke.ps1` 扩展后全绿（devices 见三台 MuMu ADB 口、
    connect 成功、status connected、screenshot 回 1280×720 JPEG 且带 seq 头）；
    前端 `nsh check/test/build` 通过（设备列表点选连接 + Image 预览已接线，
    视觉效果待人工 `nsh run ui` 确认）。
- **2026-12-13 功能骨架定版（MaaFgo/BBChannel 调研）**：对照 MaaFgo 35 个任务、
  BBChannel 功能清单，建任务注册表
  （`games/fgo/native/task_defs.zig`，22 条带分组，新条目暂定选项）、
  core 占位模块 12 个文件（task_farm/mail/login/daily/lottery/scan/enhance/story/misc +
  navigate/support/plan）、引擎分发泛化（preview 真循环、其余桩启动告警后收尾）、
  `/api/tasks` 改注册表全量输出（TaskDef 新增附加字段 group）。对照全表见
  `docs/feature-matrix.md`（含 BBC 非集成项与命名冲突 lottery/infinity-pool 的区分）。
  验证：单测全绿（含注册表唯一性与 JSON 真解析）、实机 tasks=22 四组齐、farm 桩启动
  SSE 告警可见、未知任务报错；期间抓到两处手写 JSON 引号 bug 并补真解析回归测试。
- **2026-12-13 Phase 2 preview 闭环落地**：
  - 引擎任务线程：`/api/tasks/start` 接真（仅 preview，未连设备自动连接，interval 默认 300ms）、
    捕获循环以间隔截图→JPEG→刷帧缓存→发 SSE frame 事件；`/api/tasks/stop` 同步停机并等线程退出；
    运行中 `/api/screenshot` 改发缓存帧。未知任务/重复启动明确报错。
  - SSE 正式化：引擎事件枢纽（环形缓冲 512、序号递增、log/status/frame 三类事件），
    断线带 `Last-Event-ID` 补发、超窗从最早保留事件续传，空闲 5s 心跳。
  - 模板商店第一刀：`TemplateStore` 缓存结构 + reload 重数目录并清空缓存，
    `/api/admin/reload` 返回 `{ok, templates, count}`；按名懒加载解码随模板匹配切片落地。
  - 验证证据：单测全绿（事件序号/补发游标/环淘汰、运行中发缓存帧、未知与重复启动被拒、reload 清缓存与计数）；
    `dev/smoke.ps1` 扩展后全绿（start→运行中→SSE frame 事件→stop→已停止 全链路）；
    SSE 手工实测断线补发（Last-Event-ID: 11 重连后直接续 id 12，无合成首帧）；
    前端补 开始预览/停止/重载模板 按钮，`nsh check/test/build` 全绿。
- **2026-12-13 D2 MuMu 高速通道落地**（详见 `docs/device-connection.md` 第 4 节）：
  - `framework/device/device_mumu.zig`：Paths 定位（`AUTOMATION_MUMU_PATH`→进程→常见路径，nx_main/shell 双布局）、
    MuMuManager info/version 子进程与 JSON 解析、版本门槛（< 6.3.2.0 时列表标注且 connect 拒绝并指引 ADB）、
    nemu 9 函数加载（自声明 kernel32 LoadLibraryExW/GetProcAddress——0.16 的 std.DynLib 在 Windows 是 compileError）、
    句柄注册表+引用计数、截图回绕翻转与分辨率变化内部重试、触摸（pointer 从 1 起、16ms move 插值、整段手势持锁）、
    按键 Android→Linux 完整映射表（转写自 Maa MuMuPlayerExtras）、文本字节计长。
  - `framework/device/device_mumu_win.zig`：Toolhelp 进程快照定位 MuMuNxDevice.exe 反推根目录（0.16 无此绑定，自声明 extern）。
  - 引擎：`/api/devices` 合并（MuMu 运行中条目在前，同台双入口）、connect 空 serial 优先 MuMu、空错误可读。
  - 验证证据：单测全绿（实例 JSON/版本门槛边界/键码关键项/序列号/行翻转）；
    门控真机测试 `AUTOMATION_MUMU_TEST=auto` 直跑 test.exe 31/31（实例 0 帧 1280×720、连拍 20 帧 capture 平均约 5ms、tap/swipe/key/text 通）——注：经 `zig build test` 跑时 DLL 的 printf 会污染 runner 的 stdout 协议行（测试本身通过，直跑 exe 为准）；
    HTTP 实测：devices 见 mumu:0 在首位、connect/screenshot 通、ADB↔MuMu 来回切换干净、mumu:9999 报可读错误；
    **翻转正确性实证**：同屏 MuMu 帧 vs ADB 帧采样平均像素差 4.12（翻转版 249.59）。
- **2026-12-13 裁剪 OpenCV shim 集成（模板匹配选型）**：
  - 选型：确定 OpenCV 5.1.0 只编 core+imgproc（关 IPP/OpenCL/FFMPEG，AVX2 派发），
    静态链接进单个 `automation_opencv_shim.dll`（5.42 MB，链接器死代码剥离；官方全量
    79.5 MB、裁剪共享库 19.7 MB），性能与官方全量基本一致；脚本与踩坑见
    `third_party/opencv-shim/README.md`。期间定位 `cv::minMaxLoc` 含 NaN 时漏最小值
    的问题，shim 内改手写扫描跳过 NaN/Inf。
  - 集成形态：`framework/vision/opencv_shim.zig` 经 LoadLibraryExW 动态加载（kernel32 自声明，
    同 MuMu 模式），`zig build -Dopencv=true` 把 DLL 装进 `zig-out/bin`。
  - 验证证据：`zig build test` 全绿（62/62，含 shim 匹配植入模板用例）；
    `zig build -Dopencv=true` 后 `zig-out/bin/` 有 exe + shim DLL，实机启动
    `/api/version`、`/api/status` 正常。
  - 注：同日早期曾落地纯 Zig SQDIFF_NORMED 模板匹配基线及配套基准，
    后生产全量切到 OpenCV shim；该实现与基准已于 2026-12-17 清除（见下方记录）。
- **2026-12-13 参考项目与文档**：主要参考确定为 MaaFgo、FGO-py、BBChannel、
  MaaFramework，已浅克隆到仓库外临时目录 `D:\Coding\fgo-refs\`
  （MaaFgo `614e1f5c` 约 416 MB、FGO-py `7b0cb32`、MaaFramework `30ec971`、
  BBChannel `e3013ad` 仅 README）；参考用途与许可证注意已写入 `README.md`
  「参考项目」节，agent 工作守则新建 `AGENTS.md`（含许可证红线与 Zig 0.16 踩坑清单）。
- **2026-12-13 OCR 集成落地（Phase 6 提前，rec+det 全管线）**：选型定版为官方预编译
  onnxruntime.dll 动态加载 + 现有 fp32 PP-OCRv4 mobile 模型（不走 minimal 自编译/int8，
  理由见下方基准与取舍）。选型前先做性能实测（`dev/bench_ocr.zig`，Ryzen 5 5600 +
  System32 ORT 1.17.1 + MuMu 真实帧）：原生纯 Run rec 48×320 默认线程 10.9ms（intra=1
  慢到 28.9ms，故 rec 用默认线程数、det 用 4 线程 62.5ms）；方案 rec 端到端数字框
  合计约 7~11ms、det 全帧（预处理+Run+DB 后处理）70ms，均在 300ms 回路预算内；
  长行裁剪区实测解出「有从者：/228/1000/」conf 0.894、det 检出 65 框。
  落地：`framework/vision/ort.zig` 真实现（LoadLibraryExW→OrtGetApiBase→GetApi(17)，`@cImport`
  vendored v1.17.1 头文件只取类型，dll 搜索顺序 AUTOMATION_ORT_DLL→系统→ocr 目录）、
  `framework/vision/ocr.zig` 接口补 allocator 参数与所有权语义、engine 经 `initOcr(ocr_dir)`
  接线（失败 warn 降级 NullOcr），main 的 `-ocr` 参数自此真生效。预处理/CTC/DB
  后处理逐项对齐 ingot 语义（48 高、>1.5× 最近邻、ImageNet 归一、0.3/0.6/1.5 阈值）。
  验证：`zig build test` 全绿（CTC/数字/裁剪宽单测 + AUTOMATION_OCR_TEST 门控管线实测）、
  ReleaseFast 构建、服务器实启日志「OCR 已加载 (onnxruntime 1.17.1)」、`dev/smoke.ps1` 全绿。
  未做：minimal-build dll 与 int8 模型未实测（本机 Python 不可用、无现成量化模型），
  分发体积有硬限制时再以同一基准复测后引入；官方 1.17.2 dll 大小/速度打包时复核。
- **2026-12-13 Phase 3 切片 1 地基落地（来源纠正随行）**：
  - **来源纠正（用户定版）**：core 语义与常量以
    FGO-py（Detect：IMREAD_UNCHANGED+alpha mask、默认阈值 0.05、截图 INTER_CUBIC 归一化
    1280×720、IMG_CN 区服覆盖）、MaaFgo（自定义识别的模板匹配形状）、MaaFramework
    （TaskerContext 能力面）为准。
    AGENTS.md 纪律节已同步修订。
  - `framework/vision/templates.zig` 补齐按名懒加载：vendored `stb_image.h` v2.34 解码（实现 TU
    `stb_image_impl.c`），区服子目录优先回退基底，alpha>127 为 mask；
    缓存改堆分配稳定指针（reload 后失效，运行中禁 reload）；新增 `loadImage`、`names`。
  - `framework/vision/vision.zig` 新增 `fit/resize/toNormalized`：Catmull-Rom 双三次（与 FGO-py
    INTER_CUBIC 同族）缩放/归一化到 1280×720，取代不引入 stb_image_resize2 的决定。
  - `games/fgo/core/context.zig` 由令牌骨架扩为完整 Context：Refresh（截图→Fit→帧回调）、
    Tap/Swipe/Key/Text/LaunchApp/StopApp、Match/MatchAny（默认阈值 0.05）、
    OCRInt/OCRText、TemplateNames/TemplateImage、Sleep/WaitUntil、Logf。
  - `framework/engine/engine.zig` 接线：`createContext()` 注入设备/模板/OCR/日志/帧回调与共享
    `task_token`（start 复位、stop 置位）；preview 循环与 Context 帧回调共用
    `storeTaskFrame` 回写预览缓存并发 frame 事件。
  - 验证证据：`zig build test` 81/82 全绿（1 跳过为门控项；新增模板加载/区服回退、
    Fit、Context 命中点击/未命中/WaitUntil/OCR 错误语义、engine 接线用例，均以真实
    模板目录对拍）；ReleaseFast 构建通过；`dev/smoke.ps1` 全绿。
  - 未做：非 16:9 真机帧的黑边裁剪（FGO-py 按渲染区裁边，本机 MuMu 1280×720 不需要，
    归 D3 真机加固）；OpenCV shim 快路径尚未接入 `Context.Match`（detect 切片再接，
    保持既有匹配语义）；生成表 TSV 待 detect_map/navigate 前生成。
- **2026-12-13 自动化最佳实践方案归纳**（`docs/best-practices.md`）：结合 MaaFgo 官方文档
  （原生战斗结算/识别耗时优化/高级策略/羁绊满停等实录）、MaaFramework Pipeline 协议文档与
  FGO-py 源码，整理五层分工、识别纪律（ROI 优先、计分族不混阈值、OCR 按需单槽读、
  计划状态免读）、战斗纪律（计划优先于补位、分层选卡、fail-closed 状态机、开战核验冻结）、
  结算链显式分支（单次 ESC + 复核、禁盲点兜底）、验证方式（离线回放优先、实机清单化），
  并给出与本项目各切片的来源映射（第 9 节）与反模式清单（第 10 节）。
  关键修正：MaaFgo 有原生自动战斗（`agent/battle/` 约 1.15 万行，pipeline 默认路径），
  turn/battle 切片以此为主参考，BBC 仅保留边角引用、不作执行核心。
- **2026-12-13 用户目标定版**：默认形态为「全自动最优打法」——不管什么队伍，选全自动即由
  decider 自感知（编队身份/宝具充能与颜色/卡面归属）后按最优策略执行，不要求用户逐从者
  配置；手动编队、自定义技能序列（plan）为后续扩展覆盖层，永远不作为全自动的前置条件。
  card/detect/turn 切片均按此口径验收（无方案、无逐从者配置时仍能打出合理最优解），
  详见 `docs/best-practices.md` 第 5.1 节。另内置常见 Boss 打法预设库（单体爆发/充能压制/
  长战循环/特殊机制四类，命中条件由感知确证、未命中回落全自动，预设为随包 JSON 数据、
  用户可覆盖，见最佳实践第 5.6 节），随 turn/battle 引擎落地后逐条补入并附验证证据。
- **2026-12-13 Phase 3 切片 2 card 落地**：`games/fgo/core/card.zig` 由占位替换为正式打分：
  逐字平移 FGO-py `ClassicTurn.selectCard` 无宝具公式（卡色权重 [.8,1.,1.1] 按
  Arts/Quick/Buster 序、相性 [1,1.7,.6]、位置权重 [1,1.2,1.4]、暴击率 星数/10、
  首卡红卡 +0.3、同色链 4.8、同组连锁 (firstBonus+1)*3/1.8*resist[首卡]、封印整段加成归零），
  60 排列全枚举取最大（平局字典序首个）。已知源内差异原样保留并注明：Classic 分支卡色权重
  序与同文件 `Turn.evaluate` 的 [1,.8,1.1] 不同，turn 切片引入带状态评分时再收敛。
  验证：`zig build test` 87/88 全绿（新增手算数值对拍、同色链/连携加成、红卡置首、
  避封印、暴击弱点加权、200 组确定性伪随机合法性）。未做：宝具就绪的 NP 填位排序、
  `Turn.evaluate`（敌方血量/充能/NP 就绪状态量）、MaaFgo decider 补牌分层，均归 turn 切片。
- **2026-12-13 Phase 3 切片 3+4 核心链路落地（detect/turn/battle/farm 到结束）**：
  - **点击纪律定版（用户纠正）**：全项目禁止写死坐标点击，一律识别驱动
    （命中中心/识别矩形中心/目标列中心），FGO-py 的 KEYMAP 固定点仅作矩形来源
    （`games/fgo/core/keys.zig` 重写为识别矩形表）；助战条目按旗标模板行锚点定位、
    编队开始按钮按 battlebegin 命中中心点击，定位不到即停机。
  - `games/fgo/core/detect.zig` 全量感知：FGO-py Recognizer 矩形/阈值逐字平移
    （isTurnBegin/isBattleFinished 等 20+ 判定）、卡色/相性/暴击/封印感知、
    卡面分组聚类（原算法）、技能就绪/选人列中心、宝具就绪（充能条亮度三通道均值，
    已修正含 alpha 的口径差）、敌方 HP/充能计数（连通域）、职阶与从者身份识别、
    死亡监视（头像指纹 + 助战标记基线）。
  - `games/fgo/core/turn.zig`：ClassicTurn 全移植（技能表门控分派、选人/换人、NP 优先选卡
    与评分选卡、skills JSON 配置解析）与 Turn 状态感知分派（技能类型码 1–9 状态门控、
    evaluate 评分含组切换/NP 未满/三色码加成），servant 数据经 `games/fgo/tools/gen_servantdata.ps1`
    从 FGO-py 元数据生成 `games/fgo/tables/servantdata.tsv`（465 行）并内嵌解析（`games/fgo/core/tables.zig`）。
  - `games/fgo/core/battle.zig` 单场状态环（回合→挂起 ESC→彩箱→胜/败，max_turns fail-closed；
    未知界面只等待不盲点，收敛源实现的每轮 back 盲点）与 `games/fgo/core/task_farm.zig`
    刷本主循环（进本编排、识别驱动助战、结算推进、吃苹果策略、次数收口），
    engine `startTaskOpts` 真分发 farm（HTTP 解析 times/max_turn/settle_ms/strategy/
    skills/plan/apples 等选项并复制持有），farm 进度实时写 stage/turn。
  - 验证证据：`zig build test` 全绿（detect 合成帧判定/卡色/分组/技能就绪/宝具就绪、
    keys 矩形中心、Classic 宝具分支点击序列、skills 解析、排列枚举、servantdata 解析）；
    ReleaseFast 构建通过；`dev/smoke.ps1` 全绿。
  - 未做（Phase 4/后续）：关卡导航 quest、高级助战筛选、自动编队。
- **2026-12-13 plan 执行与打法预设库落地**：
  - `games/fgo/core/plan.zig`：操作序列 JSON 解析（`turns[]`，字段 servant_skills/master_skills/
    swap_skill/noble_phantasm/target/cards，越界值显式拒绝，Plan 持有字符串并有 deinit）；
    `games/fgo/core/turn.zig` PlanTurn 执行器（显式技能对/`all` 通配、御主技能、换人序列、
    宝具就绪门控、显式卡下标；未给字段回落评分），battle 新增 `.plan` 策略。
  - farm 接线：`plan` 文件读盘解析成功即切 plan 策略；失败告警并回落自动。
  - `games/fgo/core/presets.zig` + `games/fgo/tables/presets.json`：内置四类机制模板
    （safe/burst/np-loop/charge），`preset` 选项按 id 启用；用户 plan 文件优先于预设；
    预设条目为机制模板，具体 Boss 条目按 `docs/best-practices.md` §5.6 纪律
    （回放/实机证据）后逐个补入。
  - 验证证据：`zig build test` 全绿（plan 解析/越界拒绝/空 turns、PlanTurn 显式出牌
    点击序列、预设库解析与查找）；ReleaseFast 构建与 smoke 复跑通过。
- **2026-12-13 Phase 4 起手（小任务 + 助战筛选）**：
  - `framework/vision/png.zig`（stb png_to_func 编码）与 `core/task_misc.zig` 截图任务真实现
    （抓帧→PNG→`debug/screencap/screenshot-<ts>.png`，默认目录可经 `output` 覆盖）；
  - `close-game` 接真（经 Context.stopApp，ADB 通道支持；失败可读告警）；
  - `core/support.zig` 助战筛选第一版：`support` 选项 JSON（servant_id/template/max_refresh），
    定向从者头像模板或指定模板在列表内匹配后点命中中心；旗标行锚点兜底；
    刷新有上限、定位不到即停机（识别驱动纪律）；farm 的助战选择改为调用它。
  - 验证：`zig build test` 全绿（PNG 签名/尺寸、助战配置解析、合成界面定向头像命中并
    点中心）；未做：礼装/技能等级/宝具等级筛选（待模板资产齐备）、导航与日常任务。
- **2026-12-13 UI 设计方案定版**（`docs/ui-design.md`）：明确 Web / Windows 桌面 / Android
  三端共用策略——以 NSH 原生 `shadcn/ui` Token 与 `nsh/base` 无头组件为统一内核，外框按端自适应
  （Windows 采用 Win11 浅色 Mica + `TitleBar` + `Tray` + 三栏 `ResizablePanelGroup` 工作台；
  Android 借 `TabBar`/`NavStack`/`Sheet`/`ripple` 原生壳层）；按用户散光需求定为**亮色优先**
  （`appearance: "light"`、柔纸底 `#F5F6F8`/卡片白 + 高对比深炭字 `#181A1F`、禁止淡灰小字与亮底浅色日志字）。
- **2026-12-13 Windows 桌面工作台 Mock UI 落地**（不接真实后端）：
  - `ui/nsh.json`：配置 `"appearance": "light"`、散光友好亮色 `cssVars` 主题及 `clipboard`/`picker`/`windows` 权限；
  - `ui/src/mockData.ts` + `ui/src/store.ts`：逐字镜像 `games/fgo/native/task_defs.zig` 全量 23 项任务（标明 11 项已接真 / 12 项 Phase 4 骨架）、4 个模拟设备（含 `mumu:0` 高速与 `unauthorized`/`offline` 异常态）、Mock 运行推进器、300 行日志环、`Storage` 参数与布局缓存；
  - `ui/src/components/{ui,TitleBarBar,TaskSidebar,HomeOverview,TaskWorkbench,MonitorPane,SettingsDialog}.tsx` + `ui/App.tsx`：采用 **「1+1」结构 + 亮色标准 Mica**（默认居中紧凑窗口 `740×615`，左栏 `154px` 首位为「首页」且默认进入，其余仅默认展开「常用」、其余分组默认折叠并加粗一级/缩进二级区分层级）——`backdrop="window"`（标准 Mica + `bg-[#F4F6F9]/55` 雾白基底，修正 Mica Alt 浅色偏灰问题）承托透明顶栏与左栏（纯白圆角 + 左侧短蓝竖条选中态）；右侧主画布按页面自适应：**首页 `HomeOverview` 独占全画布且不挂右侧预览与日志**，采用 `CHALDEA PORTAL` 冰蓝渐层 Hero 名片 + `Canvas` AP 环形仪表/矢量星环与 Bento 数据矩阵 + 3 张快捷启动卡（支持 `CenteredDialog` 编辑单账号资料）；切至 `实时预览` 或任意任务则拆出 `TaskWorkbench` + `176px` `MonitorPane`（中栏微雾底 `bg-[#F6F8FB]/75` 承托单列紧凑纯白设置卡片 `~38–40px` 与去粗体轻排版；右栏为 `bg-[#EEF1F5]` 16:9 浅灰占位背景框与弱对比度「时间 `10px #949CA6` + 正文 `10.5px #6E7781`」双行日志流，全站隐藏滚动条，窄窗 `< 660` 收起左栏、`< 580` 任务页切双页 `Tabs`），并全量补齐 Argus 风格原生微动效。
  - 验证证据：`nsh check`、`nsh test`（5/5）、`nsh test --target windows`（5/5 真实 Windows 宿主运行，含 `CenteredDialog` 居中与遮罩关闭校验及实拍展开/折叠/浮层截图复核）与 `nsh build App.tsx` 均通过；未做：接入真实 `api.ts` HTTP/SSE 与 `Tray` 系统托盘。

- **2026-12-13 automation-mcp 调试工具面落地**：
  - `framework/protocol/mcp.zig` + `games/fgo/host/mcp_main.zig`：stdio MCP 服务器（JSON-RPC 2.0/每行一帧），复用 `neo_fgo.Engine`，暴露 20 个工具：`list_devices`/`connect_device`/`status`/`list_tasks`/`start_task`/`stop_task`、`screenshot`（`inline=true` 返回 base64 image）/`frame_info`、`template_names`/`match`/`match_any`/`ocr`、`tap`/`swipe`/`key`/`input_text`/`wait_template`、`events`/`reload_templates`/`publish_log`。参考 MaaMCP 工具面与坐标约定（AGPL，仅借鉴思路），零新依赖、不链接 MaaFramework。
  - `build.zig` 增加 `automation-mcp` 可执行文件目标；`docs/mcp.md` + `dev/mcp-config.json` 记录工具语义、SQDIFF 分数方向（越低越像）与客户端配置。
  - 验证证据：zig 0.17.1 `zig build` 通过；stdio 握手/`tools/list`/`status` 正常；MuMu 16384 实机量到 `menu` 0.003 命中、`summon/back` 对主界面「通知」误匹配 0.077（印证召唤阈值 0.05 的必要性）；`ocr`/`wait_template`/`screenshot`（含内联图片）/`start_task`+`status`+`stop_task` 端到端通过。

- **2026-12-13 日常链路实机打通（MCP + MuMu 16384，全程未跑单测）**：
  - `framework/protocol/mcp.zig`：`tap`/`swipe` 参数原为 1280×720 像素却直传 `ctx.tap`（要 0..1 归一化），导致调试点击落到屏幕外；已用 `vision.toNormalized` 修正。
  - `games/fgo/core/context.zig`：生产识别**全量切到已集成的裁剪 OpenCV shim**（`opencv_shim.Matcher`，一帧多问复用），不再用自实现纯 Zig 匹配；DLL 缺失改为 fail-closed（记 error + 未命中），不再静默回退。`refresh` 后按帧重建 matcher。
  - `games/fgo/core/task_daily.zig`：修 `waitMain` 取帧失败分支跳过超时检查的 bug；去掉主界面/召唤子页盲按 `key(4)`（会弹「是否退出游戏？」遮挡 UI），改为识别驱动（back/结果页/决定弹窗模板）+ fail-closed；新增退出确认框 OCR 检测与取消；连续步骤间 MENU 点击加长等待 + 一次重试（OCR 判断抽屉是否已开，避免点关）。
  - 性能证据：切 OpenCV + ReleaseFast 后单次 MCP match 总耗时 ~0.9s（含截图/fit/JPEG 回写），任务内一帧多问复用 matcher 后一键日常全程 ~51s。
  - 功能证据：实机跑通 `daily-fp`（进召唤→友情页→未见免费按钮→幂等跳过→回主界面）；`daily-permanent`（今日次数已用→幂等跳过）；`daily` 一键日常 3/3 步（login + daily-fp + daily-permanent）全部完成、无 error。OpenCV 分数仍满足阈值：`menu` 0.0034 命中、`summon/back` 主界面误匹配 0.077 拒绝、付费按钮对免费模板误匹配 0.15 拒绝。
  - 未做：`daily-battle`（选关导航 `navigate.zig` 仍是骨架；当前模板库只有 `summon/`，缺地图/章节/关卡模板，且涉及 AGPL 资源来源登记）；`daily-story` 有偿 1 石默认关闭、未实抽（仅确认门控）；`mail`/`lottery` 仍为骨架。

- **2026-12-13 地图导航 + daily-battle 接线（MCP + MuMu，全程未跑单测）**：
  - `games/fgo/core/navigate.zig`：从骨架改为识别驱动状态机（主界面 → KEYMAP 空格矩形进终端 → 章节条目 → 节点菱形 + 偏移 → 关卡面板「>>」→ 助战选择）；战斗/连续出击/结算态直通 farm；fail-closed 超时停机。
  - `games/fgo/tables/places.tsv`：转出 314 行（list/map/mictlan/ordael），为后续任意 quest 导航留数据地基（本轮未用到表内坐标）。
  - 模板补充（AGPL 来源登记）：`map/entrance/*`、`map/atlas/*`、`map/*.png`、`listbar.png` 来自上游 FGO-py；`main_story/next*.png` 来自 MaaFgo cn 资源；`support/npcflag` / `npc` 来自 MaaFgo；`map/chapter_entry` / `quest_node_mark` / `quest_enter` / `support/npcflag` 从 MuMu 国服截图裁剪。提交需注明 MaaFgo AGPL-3.0 来源。
  - `task_daily.zig`：显式 `steps` 覆盖清单 `enabled=false`，使 `daily-battle` 可单独跑；每场先导航再交 farm 打一场。
  - `task_farm.zig`：新增「已到助战选择」分支（OCR 二次确认避免章节地图误判）；`support.zig` 助战旗标 ROI 放宽以匹配国服截图模板。
  - `context/detect/mcp/opencv_shim`：生产识别全量走裁剪 OpenCV（上一轮）；本轮移除 detect 内所有纯 Zig 匹配调用，无回退。
  - 验证证据：`daily` steps=battle 实机跑到助战选择 → 选助战 → 开战 → 连续 11+ 回合推进（整场 14 回合可打完）；战斗结果「连续出击」对话框被识别并交回 farm。
  - 未做/待加固：结算后「战利品详情弹窗」会卡住（farm 结算推进点 attackRect 会误点战利品图标），下一轮改成 OCR/模板识别「关闭」+「下一步」；places 表的 atlas 相机导航尚未接入状态机。
- **2026-12-13 自动幕间副本代码落地（worktree `dev`，按 `docs/interlude-plan.md` 定版方案）**：
  - 模板：从 MaaFgo（AGPL-3.0）导入 `chaldea_gate/主界面页签-迦勒底之门`、`chaldea_gate/幕间物语`（已预裁 200×68）、`后退按钮`、`battle/是`、`free_quest/clear` 五张，并在 `games/fgo/templates/README.md` 逐条登记来源/尺寸/阈值。
  - 识别层 `games/fgo/core/detect_interlude.zig`：ROI/阈值逐字平移 MaaFgo pipeline；BGR→HSV 暖色行候选（亮卡定位 + 暗卡补漏 + 地图背景拒绝）、逐行 OCR 分类（stage/interlude/ap0/锁定/完成/accepted 判定式，字距拆分与国服文案兼容）、`same_list` 标题色带签名、界面判定（迦门页/总列表/专属地图/限制编队/跳过/确认/返回）、点击点由行矩形派生（x=row.x+326、y=row.y+74）、滑动端点由 ROI 派生；OCR 失败与不确定行一律 fail-closed。
  - 状态机 `games/fgo/core/task_interlude.zig`：主循环含启动已选关接管、列表/地图扫描（bound 400/12 + 双帧稳定）、逐帧进本分派（战斗/地图/纯剧情）、限制编队自动处理、助战与开战核验、战斗复用 `task_farm.fightOnce`、战后 10 空格吞弹窗、剧情跳过 OCR+确认+4s 等待、结算回列表/有界重进防循环；纯剧情计次、进地图不计次、完成上限 `max_challenges`。
  - `games/fgo/core/task_farm.zig`：`eatApple` 公有化、抽出 `fightOnce`/`readPlanFile`，`FarmOptions` 附加三字段（farm 自身行为不变）；`engine.zig` 增 `interludeLoop` 与选项持有、`http_server.zig` 解析三选项、`tasks.zig` 补 interlude 选项、`task_story.zig` 移除已实现的 interlude 桩。
  - 验证证据：Zig 0.17.1 `zig build` 通过（automation-server/automation-mcp 双目标）。按单元测试纪律未跑 `zig build test`；按用户交代**未连接本机 MuMu**（另一 agent 正在使用），真机闭环（MCP 量迦门/幕间页签分数、start_task→events→stop_task、阈值/ROI 校准）留待设备可用后执行。
  - 未做：真机验证与阈值校准；`support.zig` 的 `fallback_after_refresh`（刷新 N 次用首个可用助战）与 Chaldea 助战方案；奖励详情弹窗的专属模板（现用 OCR 证据 + 矩形中心兜底）；`free-quest`/`story-push`/`map-nav` 仍是骨架。

- **2026-12-13 整理礼物盒代码落地（worktree `dev`，来源以 MaaFgo/FGO-py 为准）**：
  - 模板：从 MaaFgo（AGPL-3.0）导入 `giftbox/` 下界面标志/全部领取可领与领完/满盒提示/领取确认/筛选决定/重置/星级未选中/勾选框/三星~五星狗粮图标，从 FGO-py（AGPL-3.0）导入 `mail/1..6` 与 `mail/unused/7..9`；`games/fgo/templates/README.md` 逐条登记，并注明 MaaFgo CCOEFF 阈值需换算为本工程 SQDIFF 阈值。
  - `games/fgo/core/task_mail.zig`：筛选链（礼物盒确认 → 筛选面板复核 → 回顶 → 重置 → 从者经验值 OCR 复核 → 星级模板/取色 → 决定）与两种领取模式（`stack`：MaaFgo `box_action._filter_get` 的左列狗粮图标定位 + 相对数字 ROI + 勾选框模板/颜色 + 每批 10 次下滑 + 领取选中；`all`：可领取模板 + 领取确认 + 已领完停机）；满盒/断网弹窗识别即停；`max_stack` 保持本项目「≤ 上限才领取」的已定版语义（不改 DTO）。
  - 点击纪律：模板命中中心、已识别矩形中心、OCR 证据后的固定 UI 按钮中心；`findAllMatches` 递归切行 ±36px（FGO-py 行距），翻页差异率 0.01 双帧稳定。
  - `task_farm.FarmOptions` 附加 8 个 mail 字段，`engine.zig` 增 `mailLoop`，`http_server.zig`/`mcp.zig` 解析 `mode`/`max_stack`/`max_select`/`star3..5`/`scrolls_per_batch`/`max_batches`；`docs/mcp.md`、`docs/feature-matrix.md`、`AGENTS.md` 状态同步。
  - 验证证据：Zig 0.17.1 `zig build` 通过（automation-server/automation-mcp 双目标），新文件 `zig fmt --check` 通过；按单元测试纪律未跑 `zig build test`，按用户交代未连 MuMu，真机校准（阈值/ROI/翻页落点）待设备空闲后经 MCP 完成。

- **2026-12-13 搓丸子/无限池连抽代码落地（worktree `dev`，MaaFgo/FGO-py 为准）**：
  - 模板：从 MaaFgo（AGPL-3.0）`base/image/无限池/` 导入 `lottery_details_cn`、`draw_one_cn`、`draw_ten_cn`、`draw100_ch`、`result_return_cn` 五张到 `games/fgo/templates/lottery/`，登记来源与 SQDIFF 阈值换算。
  - `games/fgo/core/task_lottery.zig`：奖池页双证据识别（抽奖详情模板/OCR + 剩余数量标签）、票数 OCR（ROI `(983,51,110,27)`）、抽取按钮（1/10/100 模板 + 亮字像素数门控）、结果页返回（模板 + 亮字）与满盒/券不足停机；连续 5 轮「点击后票数未变化/读数失败/无可点按钮」即停（FGO-py `lottery()` 语义）；`max_taps` 点击上限；不使用写死键位。
  - `FarmOptions` 附加 `lottery_max_taps`，`engine.zig` 增 `lotteryLoop`，`http_server.zig`/`mcp.zig` 解析 `max_taps`；`AGENTS.md`、`docs/feature-matrix.md`、`docs/mcp.md`、`games/fgo/core/README.md` 状态同步。
  - 验证证据：Zig 0.17.1 `zig build` 通过（双目标），新文件 `zig fmt --check` 通过；按纪律未跑单测，按用户交代未连 MuMu，真机校准（模板阈值/亮字计数/结果返回等待）待设备空闲。

- **2026-12-13 无限池完整版代码落地（worktree `dev`，MaaFgo 为准）**：
  - `games/fgo/core/task_infinity_pool.zig`：自动从活动报酬（OCR + 前景亮字双证据）进入奖池；活动奖励选择弹窗用候选 OCR 或 `final_supply_banner` 模板定位；清「清单更新提示/百抽教学/断网/结果返回」四类弹窗后再操作。
  - 连抽核心复用 `task_lottery.drawLoop`（公开为 `pub`，供 `lottery` 与 `infinity-pool` 共用）；抽空后仅当剩余数明确为 0 且有重置按钮/确认/完成提示证据才重置并进入下一箱，`max_rounds` 控制箱数（0=抽空为止）；满盒停机报告、交由 `mail` 整理。
  - 模板：从 MaaFgo（AGPL-3.0）补导 `final_supply_banner(_top)`、`draw100_help_close_cn` 到 `games/fgo/templates/lottery/` 并登记来源与阈值换算。
  - `FarmOptions` 附加 `infinity_max_rounds`，`engine.zig` 增 `infinityPoolLoop`，`http_server.zig`/`mcp.zig` 解析 `max_rounds`；`tasks.zig` 描述去掉「骨架」，`AGENTS.md`/`feature-matrix.md`/`docs/mcp.md`/`games/fgo/core/README.md` 同步。
  - 验证证据：Zig 0.17.1 `zig build` 通过（双目标），新文件 `zig fmt --check` 通过；按纪律未跑单测，按用户交代未连 MuMu，真机校准（进池 OCR/横幅阈值/重置确认落点）待设备空闲。

- **2026-12-13 构建从者库（从者 + 礼装）代码落地（worktree `dev`，MaaFgo 为准）**：
  - 数据：`games/fgo/tools/gen_servantlist.ps1` / `games/fgo/tools/gen_equiplist.ps1` 从 MaaFgo（AGPL-3.0）`servant_list.json` / `equip_list.json` 生成 `games/fgo/tables/servantlist.tsv`（476 行）与 `games/fgo/tables/equiplist.tsv`（1176 行）；`build.zig` 匿名导入 + `games/fgo/core/tables.zig` 解析。
  - 模板：从 MaaFgo（AGPL-3.0）导入到 `games/fgo/templates/inventory/`（菜单/编队/灵基一览入口/筛选/小图标按钮/星级锚点/`rarity4_0`/羁绊勾选项），逐条登记来源；2572 张 `servant_face` 与 1248 张 `EquipFaces/list` 头像通过 `-templates-fallback games/fgo/templates` 复用，不复制二进制。
  - `games/fgo/core/task_scan.zig`：MaaFgo 小图标 8 列 × 149px 行相位（星级锚 TM_CCORR_NORMED + 绿幕 mask）、从者头像 48×38×3 零均值特征矩阵、CCOEFF 0.50 + 次优差 0.06；礼装 64×18 粗筛 + 110×42 完整模板 CCOEFF ≥0.88 复核（阈值 0.85/margin 0.15）；两级粗筛降低全库匹配开销；滚动条 White-CCL 到底 + 内容静止各 3 轮（羁绊短列表走无滚动条静止 3 轮）；筛选重置链、稳定双帧、原子替换输出 JSON；`scope=servants|equips|both`、`equip_filter=all|bond`。
  - 接线：`FarmOptions.inventory_{max_pages,scope,equip_filter}`、`engine.inventoryScanLoop`（`output`/范围字符串按引擎持有）、`http_server`/`mcp` 解析；文档同步。
  - 验证证据：Zig 0.17.1 `zig build` 通过（双目标），新改文件 `zig fmt` 通过；按纪律未跑单测，按用户交代未连 MuMu，真机校准待设备空闲。
- **2026-12-13 强化类三任务代码落地（worktree `dev`，MaaFgo 为准）**：
  - 模板：从 MaaFgo（AGPL-3.0）`强化从者/`、`从者技能强化/` 及根目录导入 22 张到 `games/fgo/templates/enhance/`（导航标志/自动填充/强化确认/完成/素材不足/界面识别/解放按钮），README 登记来源与 CCOEFF→SQDIFF 换算。
  - `games/fgo/core/task_enhance.zig`：`enhance` 自动导航（MENU → 从者强化条）或接管当前已选从者，`servant_id` 非空时按头像模板在列表有界翻页定位；自动填充狗粮、突破、等级 OCR 达标停机。`skill-up`/`append-skill` 验证用户已在对应界面，3/5 技能按等级 OCR ROI 派生点击，追加技能含解放分支与硬币不足停机。MaaFgo 的硬编码 Click 不移植，改为模板命中中心/等级 ROI 派生点；全部分支有轮次上限与 fail-closed。
  - 接线：`FarmOptions.enhance_{servant_id,target_level,max_rounds,unlock_skills}`、`engine.enhanceLoop` 三模式分发、`http_server`/`mcp` 解析 `servant_id`/`target_level`/`max_upgrades`/`unlock_skills`；`tasks.zig` 选项、`feature-matrix.md`、`docs/mcp.md`、`games/fgo/core/README.md`、`AGENTS.md` 同步。
  - 验证证据：Zig 0.17.1 `zig build` 通过（双目标），`zig fmt` 通过；未跑单测、未连 MuMu，真机校准（技能 ROI 派生偏移/自动填充/素材停机）待设备空闲。

- **2026-12-13 自动补齐礼装（bond-fill）代码落地（worktree `dev`，MaaFgo 为准）**：
  - 模板：从 MaaFgo（AGPL-3.0）导入 `EquipFaces/list/` 1248 张（礼装扫描与补齐共用；补上此前仅靠 fallback 缺失的资源）与 `bond_fill/` 7 张（配置变更/编队决定/助战标记/卸下/礼装决定/满破/大图标按钮），README 登记来源。
  - `games/fgo/core/task_bond_fill.zig`：以 MaaFgo「当前编队版」为界，要求用户已停在编队确认页；识别空从者/礼装槽（灰度 std/通道差）、COST OCR（`915,671,154,43` 的 `used/max`）、本地库存 JSON id 白名单（要求 `scan_complete=true`）；候选按「羁绊礼装优先 → 星级 → 图鉴号」排序（MaaFgo 联合束搜索的保守近似），从人/礼装分别用 `servant_face`/`EquipFaces/list` 模板有界翻页定位；逐步复核 COST，最终提交编队决定。`replace_existing` 仅允许卸下重配已有礼装，已有从者与助战永不替换；任一步无证据即放弃变更回确认页（fail-closed）。
  - 接线：`FarmOptions.bond_fill_{replace_existing,max_fills}`、`engine.bondFillLoop`、`http_server`/`mcp` 解析 `replace_existing`/`max_fills`，`output` 复用为本地库存路径；`tasks.zig` 选项/描述、`feature-matrix.md`、`docs/mcp.md`、`games/fgo/core/README.md`、`AGENTS.md` 同步。
  - 验证证据：Zig 0.17.1 `zig build` 通过（双目标），`zig fmt` 通过；未跑单测、未连 MuMu；真机校准（槽位空判定/COST OCR/头像与礼装阈值/提交落点）待设备空闲。
- ✅ story-push / free-quest / map-nav 接真第一步（2026-12-13）：
  - `games/fgo/core/story_phase.zig`：移植达芬奇工房（MIT，仓库外只读参考）`story_phase.rs` 纯决策层——五道准入、候选选择与滚动去重、两个不可合并的 canonical、模糊标题三态匹配、进度验证（`Absent→完成`/`p+1>=t`）、`phaseNext` 11 级严格优先级；常量逐字平移（像素量按 1920→1280 换算）。
  - `games/fgo/core/story_observe.zig`：`scanList` 行扫描 + `observe` 画面/危险弹窗观察，ROI 为初始稿，须用 automation-mcp 真机量分。
  - `games/fgo/core/task_story.zig`：`run()` 从 `NotImplemented` 改为真实主循环，战斗复用 `task_farm` 单场环且 `apples=0`；分支选项无识别命中中心即 fail-closed。
  - `framework/engine/engine.zig`：新增 `storyLoop`/`mapNavLoop` 分发，`map-nav` 注册到已有 `navigate.run`（未重写导航状态机）。
  - 验证证据：Zig 0.17.1 `zig build` 双目标通过；未跑单测、未连 MuMu。
  - 未做/待校准：`story/{start_confirm,skip,skip_yes,reward_continue}` 四个模板需真机裁剪登记；列表行 ROI/阈值需 automation-mcp 量分；首通台账、排程器、LB7 切层、`places.tsv` atlas 寻路未做；`free-quest` 与 `story-push` 共用骨架，差异未真机验证。
- ✅ 导航弹窗全序仲裁（2026-12-13，按达芬奇工房 `cn_nav` 移植）：`games/fgo/core/nav_guard.zig` 移植 `cn_nav.rs::arbitrate_cn_modal` + `defeat_guard.rs` 判决树——AP恢复/续关/资源消耗词表、攻略提示与安全信息弹窗的严格分级，**危险永不因同时出现「关闭/取消」而降级**；`navigate.zig` 每轮刷新后先仲裁，危险零点击停机，安全提示取已识别按钮区域中心关闭。验证证据：Zig 0.17.1 `zig build` 双目标通过（临时 prefix 完整验证）；未跑单测、未连 MuMu；OCR 词表与 ROI 待真机量分。实施方案文档 `docs/story-push-mapnav-plan.md` 已按用户要求删除。
- ✅ 地图导航数据驱动升级（2026-12-13，对比结论：参考达芬奇工房的**决策纪律**更优，但其 `quests.json` 在线目录与 OCR 文字块坐标/置信度本仓没有，不能整体照搬；底层改用本仓已有的 FGO-py 选关资产）：
  - `games/fgo/core/places.zig`：内嵌 `games/fgo/tables/places.tsv`（FGO-py `fgoReishift` 数据），解析 list/map/mictlan/ordael、坐标、楼层、地标与移动序列；零分配前缀查找。
  - `games/fgo/core/nav_route.zig`：纯决策层——`ListSearch`（有界滚动 + 重复屏签名判底 + 空帧 uncertain）、`PanPlanner`（FGO-py 相机平移公式 + 达芬奇式最大平移预算/停驻 1.35x 重试）、`inMapPolygon`（FGO-py `Map.poly`，避开左右下角 HUD）。
  - `games/fgo/core/nav_atlas.zig`：帧中心 `(200,200,880,320)` 裁剪 → 0.3 缩放 → 在 `map/atlas/<章>-<节>` 上反查相机（OpenCV shim 的 haystack 为 atlas；DLL 缺失 fail-closed，不回退纯 Zig）。
  - `games/fgo/core/navigate.zig`：新增带目标路径——`chapter`/`quest` 逐级 `map/entrance/*` 模板下钻 → atlas 相机平移到 `places.tsv` 坐标并点击 → `map/<chapter>` 图标确认关卡行 → 固定行矩形点击 → 助战/结算/战斗接管；空目标保留旧 `quest_node_mark` 路径。全程接入 `nav_guard`，危险零点击停机。
  - 特殊地图：`doMictlan` 按 FGO-py `Mictlan.__call__` 固定点（电梯两步 + 地点坐标）；`doOrdael` 按 `OrdaelCall.__call__` 固定点（地标 + 小地图方向键 + 地点坐标），`5-1` 地标作为进图前缀后继续 atlas。`keys.zig` 新增 `elevatorRect`/`ordaelLandmarkRect`/`mapOverlayRect`/`mapArrowRect`。用户 2026-12-13 明确固定点可用。
  - 接线：`FarmOptions.chapter`、HTTP/MCP 解析 `chapter`、`engine.mapNavLoop(opts)` 传递并持有字符串；`tasks.zig`/`ui/src/mockData.ts` 选项与描述同步。
  - 验证证据：Zig 0.17.1 `zig build` Debug + ReleaseFast 双目标通过（临时 prefix 完整验证）；未跑单测、未连 MuMu。待真机校准：atlas 匹配阈值 0.5、章节入口阈值 0.05、章节列表回顶 12 屏/搜索 24 屏、地点列表 4 屏；Mictlan（LB7 竖井）与 Ordael（奥尔加玛丽）已按 FGO-py 固定点序列接入（用户决定固定点可用），仍待真机校准。
- ✅ 战斗速度重构 + 智能战斗 AI v2 + `fast/safe` 档位切换（2026-12-13）：
  - 全从者技能与战斗数据表：`games/fgo/tools/gen_skillmeta.ps1` 生成 `games/fgo/tables/skillmeta.tsv`（477 行）并补全 `games/fgo/tables/servantdata.tsv`（475 行至 `#487`），`games/fgo/core/tables.zig` 内嵌解析 `SkillTag` / `SkillSlotMeta` / `ServantMetaRow`。
  - 模板资源补全（登记 `games/fgo/templates/SOURCES.md`）：引入 `class/`、`class75/`、`class95/`、`class125/` 共 51 个职阶图标（含 `10-3/13-3/14-3`），从 `fgo-davinci-workshop`（MIT）缩放引入 `battle/{speed_1,speed_2,dialog_skill_use}.png`，并从 `FGO-py`（AGPL-3.0）补入 40 个新从者（含 `#444`）`portrait.png`/`card.png`。
  - `battle_profile`（`fast` 极限 3T 速刷 [默认] / `safe` 稳健高难防翻车）：贯穿 `card.zig` / `tasks.zig` / `http_server.zig` / `engine.zig`（含补齐 `farm_strategy` / `farm_battle_profile` 线程所有权防悬垂） / `mcp.zig` / `task_farm.zig` / `task_interlude.zig` / `battle.zig` / `turn.zig` 与 `ui/`（`mockData.ts` / `store.ts` / `TaskWorkbench.tsx` / `HomeOverview.tsx`）。
  - 速度与感知修复：`turn.zig` 移除 `performSeq` 选卡后 10–28s 死睡改 `tapSelectedOnly`、`accelerateSkillAnim` 连点加速 + `waitTurnBeginFast` + 动态 `waitCommandCards`、`findBattleSpeed1x` 自动切 2x、`captureTurnState` 快照将每回合 NP OCR 从至多 27 次降至 ≤3 次；`battle.zig` 缩至 90ms 轮询并节流 `isBattleResult` OCR（每 12 tick）；`detect.zig` 修复 3 敌用 `class95`（0.018–0.023 vs 原 75% 缩放 0.32–0.50）、阈限 0.18、移除战斗 HUD 误触 `battle/跳过文字`、`isServantDead` 双帧确认防瞬态误替换；`task_farm.zig` `settleBattle` 新增退出结算早退机制（25.6s→6.0s），并统一收紧非战斗点击/轮询间隔（`support` / `task_interlude` / `task_lottery` / `task_infinity_pool`）。
  - 智能 AI 决策与文档：`Turn` 修复 `np_type` 0=单体/2=辅助倒置与 `color8[picks[0]]` 首卡染错、加入 `updateTeamPlan` 主 C 动态评选、波次/血线/1T Buff/充能优先级调度、`countdown_s` 防同回合双击、多敌低血切目标 vs 单怪 Brave 连携、Mighty Chain 与残血直砍收尾；完整设计沉淀于 `docs/battle-automation.md`。
  - 验证证据：Zig `zig build`（临时 prefix `scratch/zig-out`）通过；UI `nsh check`、`nsh test`（5/5，同步修正 `App.test.tsx` `已就绪 (12)`）与 `nsh build App.tsx` 通过；MuMu `mumu:0` 上行实机通过残血收尾、Wave 1→3 完整打法及 `settleBattle` 结算。未做项：换人御主礼装未纳入 `Turn` 自动编排、`farm` 自身不跳预战剧情、高难特定 Boss 机制预设与 `safe` 档长期压测待补。
- ✅ 幕间结算修复 + 编队感知智能助战（2026-12-13）：
  - 幕间结算与过场加速：`detect_interlude.zig` 新增 `hasTapHint`（模板 `settle/tap_hint` + OCR「请点击游戏界面/获得报酬/任务完成」）、`isFadeScreen` 与 `isLoading`（「加载中」右下角检测）；`task_interlude.zig` 修复 `clearDialogs` / `skipDialogue` / `backToList` 拦截圣晶石奖励横幅与「该支援角色不存在。/退出」断线弹窗、加入支援失效回退重选、分流低频 OCR 并放宽 `reenterFromHome` 读条/主界面过渡容忍；`engine.zig` `deinit()` 补入 `stopTask()` 并清线程句柄防退程空指针/释放竞态。
  - 编队感知与智能助战：`context.zig` + `engine.zig` 新增跨关/跨任务 `TeamProfile` 画像缓存；`detect.zig` 补齐 `isChooseFriend` 顶部「助战」OCR 兜底、编队 6 槽职阶（`class` 100%）、`+助战` 徽标、五卡色（`QAABB`）与全立绘匹配、敌职阶倾向（`class75`）及 `findSupportRef`；`support.zig` 实现按 `servantlist.tsv`/`servantdata.tsv`/`skillmeta.tsv` 的 OCR 名称+宝具名消歧、职阶页签切换（`switchTab` 蓝框实认）、未知编队单次进编队预览（等 `400ms` 卡面特效落定）并返列表重选、双拐加权与敌克制打分择优；`turn.zig` 修正辅助拐不与主 C 争抢 `main_carry` 并于首回合回写精确阵容。
  - 模板补充：`games/fgo/templates/support/ref.png` 迁入并登记于 `games/fgo/templates/SOURCES.md`；文档同步至 `docs/battle-automation.md`。
  - 验证证据：Zig 0.17.1 `zig build`（临时 prefix `scratch/zig-out`）通过；MuMu `mumu:0` 端到端实测通过 `interlude`（`MaxChallenges=1`，自 `助战选择` 预览编队识得 `#444`+红卡主色、`分=46` 否定预选「尼禄」→ 返列表切暗匿者栏选中「光之高扬斯卡娅」`分=135` → 三波战斗 `主C=位1 #444` 全通 → 胜利结算安全停在「幕间物语 / 美丽错觉」，耗时 `182.4s`，退出码 `0`）。未跑 `zig build test`（按单元测试纪律未要求不主动执行）；未做项：连续多场自动接续未在同一长测中串联、部分从者无 `portrait.png` 时仅靠五卡色推算。
- ✅ 幕间多关连刷实机校准：弹窗/好友申请/编队误匹配/死亡防抖修复（2026-12-14）：
  - 弹窗与战后好友申请：`detect_interlude.zig` 新增双按钮弹窗左侧「关闭」区域 `popup_left_close`（`290,515,290,100`，适配「从者资料更新！/羁绊解锁」的 `[关闭] | [确认简介]`）以及战后非好友支援弹窗区域 `friend_req_{title,decline,accept}`（第二行 `340,190,600,75` OCR 校准与左侧 `addfriend` 模板 `0.001`）；`task_interlude.zig`（`clearDialogs`/`skipDialogue`）与 `task_farm.zig`（`isSettling`/`settleBattle`，`idle_ticks` 淡入容忍 `10→14`）同步接入自动拒签「结束」与左侧「关闭」。
  - 编队画像与防抖：`detect.zig` 移除 `readFormationSlots` 对未切分竖排多阶图集 `servant/{id}/portrait` 的误匹配，编队页仅采集职阶/助战位/五卡色分布；`support.zig` `cacheFormation` 在同队同非助战职阶未变时沿用战斗首回合已验证从者 ID；`turn.zig` 将 `isServantDead` 二次确认等待由 `90ms` 放宽至 `220ms`。
  - 验证证据：Zig 0.17.1 `zig build`（临时 prefix `scratch/zig-out`）通过；MuMu `mumu:0` 实机 `interlude`（`MaxChallenges=3`）从战后好友申请页自动点击 `[结束]` 脱困，编队感知稳定为 `主色=红(B) 推荐助战=红卡拐`，依次完成战斗（`444,314,429` 3T 选「娄希」）→ 剧情跳过 → 回顶进战斗（`444,314,316` 3T 选「奥伯龙」）→ 跨章进入「七丘之城·高卢」完成第 3 场战斗（`444,314,316` 5T），最终输出 `幕间结束（完成 3 个，战斗 3 场）`，退出码 `0`。按纪律未跑 `zig build test`。

- ✅ 战斗从者模板补齐 478–487（2026-12-14）：
  - 对比：`games/fgo/tables/servantdata.tsv` 含 475 个从者（id 至 487），但 `games/fgo/templates/servant/`（40）只到 477，478–487 共 10 个从者缺战斗识别模板；FGO-py 上游 v21.1.1 的 `fgoImage/servant/` 同样只到 477（Kazemai 注明新从者图片无法取得）。Mooncell wiki 确认 478–487 均为实装从者（478 莉莉丝、479 Kingprotea·Alter、480 小野小町、481 哈贝特洛特等）。
  - 补齐：从 Kazemai 的 Face 128×128 / Commands 256×256 图按 FGO-py 同款裁剪参数（portrait 81×63 @ (21,12)、card 98×47 @ (77,62)，由 435/450/465/477 现有模板逐像素对拍反推）生成 10 组 `portrait.png`(81×189)/`card.png`(98×141)；来源登记入 `games/fgo/templates/SOURCES.md`，复现脚本 `games/fgo/tools/gen_servant_templates.zig`（Zig 实现抓取+解码+裁剪+编码，只补缺漏不覆盖已有，与 ffmpeg 版逐像素对拍 SSD=0）。
  - 验证证据：`zig build` 通过；10 组模板尺寸核对为 81×189 / 98×141，视觉抽查 #478/#487 与对应从者灵基/卡面一致。按单元测试纪律未跑 `zig build test`。未做项：真机校准（MuMu 闲置时按 MCP 流程量 478–487 匹配分数），上游若补发官方模板需复核替换。

- ✅ 战斗识别模板补齐（2026-12-14，续）：
  - `servant_face/f_*.png`（2572 张，158×158）`games/fgo/templates/servant_face/`，与 MaaFgo 原目录逐文件核对一致（含 478–487 各 4 张 face）；现自足运行。来源 AGPL-3.0 登记见 `games/fgo/templates/SOURCES.md`。
  - 核对未缺项：`class/`+`class75/95/125/` 各 51 张与 FGO-py 一致；`cn/charasealed.png`、`cn/hougusealed.png`、`cn/still.png` 等封印/静止判定模板已在区服覆盖层就绪。此二类未改动。
- ✅ 战斗性能优化、战斗设置自检与幕间长测（2026-12-14）：
  - `战斗菜单` 会话级自检与 `2x` 倍速强制（`games/fgo/templates/battle/menu_btn.png`、`framework/engine/engine.zig`/`games/fgo/core/support.zig`/`games/fgo/core/detect.zig`/`games/fgo/core/turn.zig`）：会话首次进战斗核对标题与选项文字后校正 `技能使用确认=关`、`宝具动画匀速=关`、`缩短敌人消失时间=开`，`connect()` 或检测到 `1x` 时复位。
  - 战斗 `[perf]` 统计与无损调优（`games/fgo/core/{context,battle,turn,detect,task_farm}.zig`）：新增抓帧/OCR/点击分段日志；`isServantDead` 阈值 `0.035→0.08` 减少特效误重抓，实测常规回合感知降至 `23–58ms (4帧)`、零技能决策回合 `996–1176ms`。
  - 幕间链路与结算/剧情修复（`games/fgo/core/{detect_interlude,task_interlude,task_farm}.zig`）：补齐 `wait_boot` 抗黑屏过渡、`settle/next_step` 放宽至 `0.18`+`"下一步"` OCR+`idle_ticks=22`、`isInSettle` 残局直接结算、`.story→.battle` 切入助战、助战后 `编制限制`/`自动编成` 关闭及 45s 入场超时、置灰 `跳过` 自动点对话推进与蓝框 OCR 选项点选。
  - 真机验证（`mumu:0`，按单元测试纪律未跑 `zig build test`）：多轮累计通关 `27` 场幕间战斗；当前在齐格鲁德幕间第 3 节强制 NPC（`87/223/125` 无后排）战败后 fail-closed 停机于 `是否要撤退？`，3 划令咒与圣晶石均未消耗。
- ✅ 幕间战败自动撤退与跳过（2026-12-14）：
  - `games/fgo/core/detect_interlude.zig`：`Judgment` 新增 `title_buf` / `title_len` / `title()`，在既有 `rowText` / `classify` 扫描中零额外 OCR 开销记录本关标题。
  - `games/fgo/core/task_interlude.zig`：战败界面 `defeatedRects` 点击撤退确认（`enhance/confirm_btn` / OCR `决定`）→ `enhance/close_btn` / OCR `关闭` 返回列表，并把本关标题记入 `failed_titles[16]` 去重跳过表，后续自动推进下一条未通关 AP0 幕间（`ReleaseFast` 编译与 `zig fmt --check` 通过；未新开真机战斗）。
- ✅ 幕间标题与多职阶集火修复 + 幕间攻略策略库上线（2026-12-14）：
  - 标题跳关与多职阶集火（`games/fgo/core/{detect_interlude,task_interlude,turn}.zig`）：修复 `rowTitleBox` 裁切含 `Interlude` 英文副标题导致 OCR 短空、放宽 `hasTriCharOverlap` 去重并补充点前目标重选 `bestSingleNpTarget`/`chooseTacticalTarget`，实机已验证 `阎魔帐的秘密` 正确跳过与 `第二、或是第三届阿耳戈船英雄船员募集大会` 2T 速通。
  - 幕间攻略数据库与机制执行（`games/fgo/core/interlude_strategy.zig`、`games/fgo/core/{battle,turn,task_farm,task_interlude}.zig`）：按 Mooncell/国服攻略收录 27 条高翻车率特殊机制关与限编/强制 NPC 规则（`adds_first` / `focus_boss_first` / `rush_break` / `stall_survive` / `multi_class_sweep`），并加入单/双骑前排自适应 `.safe`、1/1 首领战 `prefers_np_recharge`、`allow_support_np`、敌方危充能加权及 100% 满血无限战续 `immortal_mask` 自动切靶规避。
  - 全模式特殊关卡攻略 JSON 化与热更新（`games/fgo/tables/quest_strategies.json`、`games/fgo/core/{interlude_strategy,support,turn,task_interlude,task_farm,task_story,context}.zig`、`games/fgo/native/task_defs.zig`、`framework/{engine/engine,protocol/http_server,protocol/mcp}.zig`、`build.zig`、`ui/src/{api.ts,mockData.ts}`）：内置 52 条涵盖幕间物语、强化任务、灵基解放、进阶关卡与主线（1.6–1.终局 / 1.5部 / 2.1–2.7 / 奏章I–IV）特殊机制攻略（含 `avoid_aoe_when_adds` 防误杀小怪与 `.safe` 无限战续自动切靶），内嵌 `@embedFile("builtin_quest_strategies")` 兜底并支持磁盘按内容变化自动热加载；`support` 固定 NPC/客将标记同步穿透 `interlude`/`story-push`/`free-quest`/`farm`。

- ✅ 飞书通知 + 可插拔渠道中枢（2026-12-14）：
  - `framework/notify/notify.zig` 抽出通用 Hub + ChannelVTable + 队列/重试/节流 + 配置持久化，多渠道路由（配置多个类型全部推送、单渠道失败只记 last_error）。
  - `framework/notify/notify_feishu.zig` 实现飞书 App/Webhook 双模式出站、扫码一键创建（RFC8628 设备码 begin/poll，自动回填凭证并把扫码人加入白名单）、`tenant_access_token` 缓存与签名。
  - `framework/notify/feishu_ws.zig` 实现长连接：`/callback/ws/endpoint` bootstrap → WebSocket（vendored `karlseguin/websocket.zig`，MIT，已为 Zig 0.17.1 打 `netRead` 补丁）→ pbbp2 protobuf 帧编解码/分片/ACK → `状态/任务列表/开始/停止/日志摘要/帮助/bind` 七命令，open_id 白名单 fail-closed，3 秒 ACK、异步派发。
  - REST：`GET|POST /api/notify/config`、`GET /api/notify/status`、`POST /api/notify/test`、`register/begin|poll|cancel`；`automation-mcp` 加 `notify_status` / `notify_test`。DTO 同步 `ui/src/types.ts`。
  - UI：`NotifySettings.tsx`（渠道列表、二维码扫码、测试、状态徽标），内嵌 MIT `qrcode-generator` 前端出码；`zig build` / `nsh check` / `nsh build` 通过，REST 冒烟通过（含 webhook 失败降级、刷新后配置脱敏）。
  - 真机验证（2026-12-14）：飞书扫码创建成功（App ID 已回填、扫码人 open_id 自动进白名单），长连接状态 `connected`，测试通知入队无错误；修复 bootstrap 需 PascalCase `AppID/AppSecret` 且不带 Bearer、poll 的 HTTP400 `authorization_pending` 需收 body、vendored WS 在 Windows 握手跳过 `writeTimeout`。
  - 未做：飞书客户端实际收到测试消息与 `/status` 双向命令的肉眼确认；其它渠道类型（接口已预留）。
- ✅ 识别性能第一批（2026-12-15，参考 MaaFramework + ok-ww / ok-script）：
  - 参考项目只读克隆在系统临时目录（不进仓库）：MaaFramework `30ec971`（LGPL-3.0）、ok-ww `4a0d432`（AGPL-3.0）、ok-script `a49f17d`（Apache-2.0 + Commons Clause）。仅借鉴思路与形状，未拷贝代码/资源。
  - `framework/vision/opencv_shim.zig`：`Matcher` 新增 `cloneForWorker` / `owns_handle`——worker 共享只读 hay handle、独享 scratch，避免每个 worker 复制整帧 RGB。
  - `games/fgo/core/context.zig`：
    - `matchAny` 改为有界并发 fork-join：最多 4 worker（`AUTOMATION_MATCH_WORKERS` 可调，0/1 退化为串行），`AUTOMATION_MATCH_MIN_PIXELS=32768` 派发门槛，`AUTOMATION_OCV_THREADS` 调 OpenCV 内部线程避免超订。调用线程完成模板加载/缓存查重并承担第 0 份工作，结果按原下标归并，best-score 语义逐字不变。
    - 帧内识别缓存：模板按 (模板指针, ROI, 阈值)、OCR int/text 按 ROI 缓存，refresh 即清；OCR 命中返回文本副本，所有权语义不变。
    - refresh 新增采样哈希：像素未变则复用旧帧 / matcher / 缓存，跳过缩放、RGB 拷贝与预览 JPEG 编码。
    - 新增 `firstHit`（Maa recognize_list 式按序首命中）、`preloadTemplates`（ok-ww 预热）、`waitUntilStable`（ok-script settle_time 稳定窗）；原 `waitUntil` 委托新接口、行为不变。
    - `PerfCounters` / `PerfSnapshot` 只附加 `match_count/match_ns/batch_count/batch_parallel_count/ocr_cache_hit/frame_skip_count`，老字段语义不变。
  - 验证证据：Zig 0.17.1 `zig build --prefix <临时目录>` 双目标通过（zig-out/bin/automation-mcp.exe 被运行中进程占用，故用临时 prefix 完整安装验证）。按单元测试纪律未跑 `zig build test`；未连 MuMu，4 外部 worker 与 OpenCV 内部线程的最优组合需真机 A/B 校准。
  - 未做：OCR 批推理（Maa OCRBatcher batch 4，需改调用面才能成组）；shim `ocv_update` 复用帧 buffer（需重编 DLL）；业务层删识别（MaaFgo 实录）未动。

- ✅ 识别性能 P0–P2（2026-12-15，继续参考 MaaFramework / ok-script / ok-ww 思路）：
  - **P0 主链路接入与缓存修正**：
    - `games/fgo/core/context.zig`：模板帧缓存改为与阈值无关的 `(模板, ROI) -> 原始分数/左上角`，换阈值不重算；OCR 文本缓存统一，`ocrInt` 复用 `ocrText`（`ocr.parseDigits`）；`firstHit` 改为按输入顺序的 4 槽窗口并发（命中后不再派发后续窗口，窗口内按下标判定，结果与串行逐字一致）；`matchAny` / `bestMatchIndex` / 新增 `selectBestEarly` / `selectBestTemplateEarly` 走常驻有界 worker 池（调用线程算 1 路 + 最多 3 worker，`AUTOMATION_MATCH_WORKERS` 0/1 退化串行，32768 像素门槛）；`matchResized` 增加 `(基础模板, w, h)` 跨帧缓存（512 上限，淘汰清帧缓存）；帧不变判断改为采样哈希 + 整帧 `memcmp` 确认，并修复非原生分辨率跳过时 raw 泄漏。
    - `games/fgo/core/detect.zig`：`score/anyMatch/selectBest/selectBestEarly/find/getTeamIndex/selectClassScore/countComponents/getCardGroup/getCardServantSlot/getFieldServantIdWithClass` 全部改走 Context 统一识别层（帧缓存 + 预处理模板 + 并发）；`selectClassScore` 用 `selectBestTemplateEarly` 并行后在输入顺序上折叠 early_stop，语义不变；`getEnemyHpAll` 合并敌方 HP ROI 批 OCR。
    - `framework/engine/engine.zig`：任务启动前预热常用模板（共享 TemplateStore）；`perf_counters` 改到任务启动时清零（MCP 跨调用可累计，`takePerf` 读取并清零）；`framework/protocol/mcp.zig` 新增 `perf` 只读工具。
  - **P1 OpenCV shim ABI v3**（`third_party/opencv-shim/shim.cpp` + `prebuilt/automation_opencv_shim.dll` 已重建）：
    - 新增 `ocv_update` 复用 Hay 的 RGB 缓冲；`ocv_tmpl_create/ocv_tmpl_destroy/ocv_match_tmpl` 把模板 RGB+mask 预处理一次挂在 `vision.Template.prepared`，所有模板释放统一走 `vision.deinitTemplate`（`templates.zig`、`detect.zig` 等已改）；`framework/vision/opencv_shim.zig` 对 v3 符号可选绑定，旧 DLL 回退旧路径。修复 `vision.makeTemplate` 透明像素 mask 未初始化（应写 0）。
    - `Context.ocvReady` 按需更新 matcher：新帧首次需要模板匹配才做整帧 RGBA→RGB，OCR-only/预览不再白转；`resizeImage/cropImage` 直接用 shim API 不触发整帧转换；MCP 的 `match/match_any/wait_template` 同步改走 `ocvReady/matchInfoTemplate`。
  - **P2 批 OCR 与按序并发首命中**：
    - `framework/vision/ocr.zig` 增加可选 `VTable.text_batch`（缺失时逐 ROI 回退）；`framework/vision/ort.zig` 实现批 rec（按相同宽度排序分组、每组最多 4 个，与单 ROI 同 shape/同采样，按行 CTC 解码）；`Context.ocrTextBatch` 先逐 ROI 查缓存再批推理，`PerfSnapshot` 附加 `match_cache_hit/ocr_batch_count/ocr_batch_rois`。
    - 调用面迁移：`nav_guard.probe` 三区批 OCR；`detect_interlude.rowText` 4 条窄带批 OCR；`story_observe.scanList` 改为两阶段（全部标题一批 + 非空行 AP/进度一批）；`support.zig` 可见助战卡扫描改为三阶段（模板锚点收集 → 全屏卡片字段一批 → 技能数字格一批），手动助战扫描两区批 OCR。
  - 验证证据：Zig 0.17.1 `zig build`（debug 默认安装）双目标通过；`zig build -Doptimize=ReleaseFast` 通过；shim 由 `build_opencv_shim.ps1` 重编（DLL 5.61 MB，导出 v3）；MuMu 实机只读 automation-mcp 冒烟：连接 `mumu:0`、`frame_info` 1280x720、`match attack` score=0.00437 命中、`match_any` 一致、OCR 加载 1.17.1 并返回、`perf` 工具输出计数。按单元测试纪律未跑 `zig build test`；未跑会点击/耗 AP 的任务，4 外部 worker × `AUTOMATION_OCV_THREADS` 的真机战斗 A/B 与批 OCR 在更多场景下的收益仍需实机校准。
  - 未做：预览 JPEG 编码移出识别线程（现引擎已有 180ms 节流，需测量后再动）；OCR 二值化/亮度预处理（ok-ww `frame_processor`，需回放对拍）；业务层删识别规则未动。

- ✅ 战斗策略 v3 / 关卡攻略 2.0（2026-12-15，按 docs/battle-strategy-v3-plan.md）：
  - **执行层（M0）**：`Turn` 阵亡槽位→友方目标列映射修正（battle_planner.targetColumnForActive + 单测）；敌方单体技能（target_kind=2）走选择覆盖层探测 + 战术敌位点击；多选分支（target_kind=3）检测选项菜单并安全取消（避免误点/卡死，自动选项选择未实现）；无限战续改为仅显式规则启用 + 连续 2 回合受击 HP 未降才标记、HP 下降清除（单测覆盖 Break 单次满血不误判）；波次覆盖每次从基础指令恢复，不再跨波累积；任务日志输出攻略命中状态/来源/备注或未匹配标题。
  - **结构化元数据与御主礼装（M1）**：新增 `games/fgo/tools/gen_battlemeta.mjs` 从 MaaFgo catalog 生成 `games/fgo/tables/battlemeta.tsv`（477 从者：ATK、宝具倍率/标记、技能扩展位掩码/充能/CD/目标/选项/回合）与 `games/fgo/tables/mysticcode.tsv`（28 礼装：order_change/图标/技能），新增 `games/fgo/core/battlemeta.zig` 解析与测试；`games/fgo/core/mystic_code.zig` 用 MaaFgo CN 素材自动识别编队页礼装（实测 id=210 confidence 0.9679、id=130 0.9693）、御主技能 CD 数字与展开态、选项菜单关键词；模板复制到 `games/fgo/templates/mystic_codes/`、`battle/digits/`、`battle/master_skill_open.png` 并在 `SOURCES.md` 登记 AGPL-3.0；`TeamProfile.mystic_code_id` 缓存识别结果。
  - **Smart 规划器（M2）**：新增 `battle_planner.zig`（宝具伤害估算、NP 回收评分、Break 单条不溢出、目标列/战续纯函数）、`battle_belief.zig`（施放/增伤持续回合记录与摘要）；`Turn` 接入宝具真实倍率估算、Break 不确定时保守保留多宝具、选卡 NP 回收/残血 Buster 加权、决策 trace；新增御主技能自动决策（治疗/生存/充能/增伤/解弱，菜单打开后读 CD 数字，按礼装表施放）与自动 Order Change（换人服技能 3，按前后排输出价值择机交换并更新缓存）；`keys.masterSkillRect(0)` 校准到 CN 实测 (1190,315)；新增只读 MCP 工具 `strategy_match` / `mystic_code_probe` / `master_skill_probe`。
  - **攻略库（M3）**：`quest_strategies.json` 扩到 137 条（advanced 54 覆盖 Mooncell 第 1～18 弹全部进阶关卡、main_story 48 补 2.7 烟雾镜/ORT、2.6 分 Boss、interlude 32、liberation 2、rank_up 1；原规则补 status/source/notes，修正清姬/齐格鲁德分类并拆分 2.6 宽泛规则）；新增 `avoid_buff_skills`（法规之城等，Turn 跳过纯增伤/回收 Buff）、`status/source/notes/guide_*`；新增 `dev/validate_quest_strategies.mjs`（137 条 0 警告）与 `docs/quest-strategy-coverage.md`。
  - **测试/构建证据**：Zig 0.17.1 `zig build`、`zig build -Doptimize=ReleaseFast --prefix <临时目录>` 通过；新增 `zig build test-battle` 仅跑战斗相关模块测试（15/15 通过，未跑全量 `zig build test`）；MuMu 0 AP 幕间真实战斗验证：farm 任务从编队页自动识别礼装、进入战斗并完成 4 回合胜利；日志验证阵亡槽位列映射、技能 trace、信念摘要、选卡与结算。未完成/风险：御主技能菜单展开态修复后尚未再跑一场真实战斗复测（此前误用 JP 模板/点击点偏移导致跳过御主技能）；敌方单体选敌与选项菜单真实 UI 未逐项实测；选项菜单当前为安全取消而非自动选项；攻略新规则多数为保守 flags，未逐关真机校准。
- ✅ 飞书进度推送修复（2026-12-15）：
  - 根因：`task_farm.fightOnceFull` 开战固定 `progress.set("战斗中", 0)`，而战斗中不再更新回合数；Feishu 渠道默认 `progress_cooldown_s=60` 合并进度，开战「第 0 回合」占掉冷却窗口，真正带回合数的「结算中 · 第 N 回合」被丢弃，任务结束又写回 `0`；另外 Engine 对所有任务的计数一律格式化为「第 N 回合」。
  - 修复：`games/fgo/core/battle.zig` 新增 `TurnHook`（每回合开始回调），`games/fgo/core/task_farm.zig` 接入把实时回合数写入进度/状态；`framework/engine/engine.zig` 的 `farmProgressSet` 对 `turn_count <= 0` 与 `战斗中` 只更新状态/SSE 不推渠道，`结算中` 推送「第 N 回合」，其它阶段推送「阶段 · 计数」。
  - 验证：`zig build --prefix <临时目录>` 通过（默认 `zig-out` 的 automation-mcp.exe 被运行中进程占用，未杀进程）；未跑单测、未发送真实飞书消息；待真机任务观察飞书收到「结算中 · 第 N 回合」。
- ✅ UI WebSocket 主通道（2026-12-15，按 docs/ui-websocket-plan.md）：
  - **后端**：新增 `framework/protocol/ui_ws.zig`，复用 60715 的 HTTP Upgrade（Zig 0.17.1 `std.http.Server.Request.respondWebSocket`），支持 `hello/snapshot/event/result/ping` 协议、命令 `status/devices/tasks/connect/start/stop/reload/capture`，二进制帧 `[1][u64 seq][JPEG]`；读线程与事件线程分离，WebSocket 写操作串行化；`framework/engine/engine.zig` 新增 `event_cond`、`waitEventAfter`、`latestFrameCopy`，SSE 改用事件条件变量；REST/SSE/MCP 全部保留。
  - **前端**：新增 `ui/src/ws.ts`（`nsh/websocket` 带 `X-Api-Token` 握手、文本/二进制解析、命令 id/pending、指数退避重连与 `last_seq`）；`ui/src/store.ts` 增加 mock/real 双模式，WebSocket 连接成功（或 REST 可达）进入真实模式，状态/日志/帧实时更新，任务控制优先 WS、失败回退 REST；`MonitorPane` 显示真实 Blob JPEG；设置页显示实时模式并提供「重新连接」。
  - **验证**：`zig build --prefix <临时目录>` 通过；Node WebSocket 握手/hello/snapshot/status/reload/stop/未知 start/capture 二进制帧通过；SSE 首帧通过；`nsh check`、`nsh build App.tsx` 通过；临时真实模式 UI 测试通过；全量 `nsh test` 4 passed / 1 failed（既有设置弹窗居中布局断言，与本次无关）。未跑 `zig build test`；未在真实 MuMu 任务中跑完整控制/帧链路；通知设置仍走 REST。


- ✅ 后端资源占用分析 + OCR 线程自旋优化（2026-12-15）：
  - **实测（ReleaseFast、mumu:0 高速通道、模拟 UI WebSocket、0 AP 幕间实战 465s）**：平均 1.66 核（773.5s CPU / 465s 挂钟），工作集均值 118.7MB / 峰值 132.6MB，私有内存均值 352.7MB / 峰值 375.6MB，线程均值 28.9 / 峰值 32，句柄约 185；WS 推帧 2028 帧 / 246MB（约 4.4fps）。空闲（连接设备+WS）CPU 0%，preview 任务 0.04 核（几乎全是 JPEG 编码）。
  - **根因**：5 个随 OCR 初始化创建、任务期间常驻 Running 的 ONNX Runtime 线程池线程在 390s 时各耗 ~115s CPU，而主任务线程仅 ~83s；任务高频 OCR（约 10 次/秒）让它们持续自旋等活。同屏全屏 OCR 基准：10 次时 1.66s CPU / 750ms → 0.28s CPU / 759ms；30 次时 5.22s CPU / 1670ms → 0.58s CPU / 1715ms（单次中位 13→15ms、p95 26→27ms，总墙钟 +2.7%）。
  - **改动**：`framework/vision/ort.zig` 的 `createSession` 用 `AddSessionConfigEntry` 设置 `session.intra_op.allow_spinning=0` 与 `session.inter_op.allow_spinning=0`（配置失败仅告警，不阻断会话）。
  - **复测**：同一幕间战斗续测 45s 平均 0.46 核（优化前 1.66 核），WS 帧约 4.5fps，任务/画面正常；`zig build` 与 ReleaseFast 临时 prefix 构建通过；未跑 `zig build test`。
  - **后续 UI 帧优化（2026-12-15 已实施）**：任务帧仅在 WS/SSE 消费者存在时编码（无消费者时跳过 180ms JPEG 节流编码，实测 14.4ms/帧）；WS/SSE 连接登记消费者，无消费者时不发 frame 事件；WS 按 `frame_seq` 去重，重连补发历史 frame 事件不再重复发送最新帧。waitFormation 已加 90→180ms 自适应退避（前 8 次快响应），其余战斗等待循环与帧缓冲池未动。
  - **watcher 通道**：`games/fgo/tools/interlude_watch.mjs` / `.py` 默认 `mumu:0`（`AUTOMATION_DEVICE` 可覆盖），连接失败自动回退 `127.0.0.1:16384`；旧 watcher ADB 抓帧约 230ms/次，`mumu:0` 约 11ms/次。

- ✅ 内存占用优化（2026-12-15）：
  - **懒加载 det**：`framework/vision/ort.zig` 不再在 `initOcr` 创建 det 会话，改为首次 `area()` 时 `ensureDetLocked()`；当前任务链只用 rec（text/text_batch），`area` 无调用。实测连接空闲工作集 60.2→50.4MB、私有 152.8→141.3MB、线程 19→17；OCR 墙钟不变。
  - **任务后释放 OCR 缓冲**：`OrtOcr.trimBuffers()` 在 `Engine.finishTask` 释放 rec/det 临时 f32 缓冲；下次 OCR 按需重建，任务内路径不变。
  - **峰值（30s 幕间战斗窗口）**：4 worker 时工作集 91.4MB / 私有 296.7MB；2 worker 时 93.4/266.8MB（私有 -30MB，工作集基本持平，短窗 CPU 0.35 vs 0.54 核）；`AUTOMATION_OCV_THREADS=1`（4 worker，未懒加载 det 时）约 97/259MB。默认已改为 2 worker（`AUTOMATION_MATCH_WORKERS=4` 可恢复旧行为）；未做长时任务速度 A/B。
  - **不采用**：关闭 ORT CPU arena/mem pattern 后 boot 私有内存 141→177MB（反而更高），延迟无收益。
  - 验证：ReleaseFast `zig build` 通过；MCP OCR、幕间任务短窗、撤退清理正常；未跑单测。

- ✅ CPU 占用优化（2026-12-15，对比 MaaFgo v2.0.52 后，完整对比与优化过程见 `docs/performance-optimization.md`）：
  - **定位（逐线程采样 + [perf] 日志）**：① 任务启动/战斗等待的轮询循环把 OCR 当每 tick 检查执行——战斗 unknown 分支每 tick 对 700×195 标题区 OCR、进战等待循环每轮 6~8 次 OCR、剧情 skipDialogue 每轮多次 OCR；ORT rec 默认 6 线程，单次 OCR 跨线程 CPU 约为墙钟 4 倍，导致 106s 任务里 OCR 占掉过半 CPU。② main/mcp/http/ws/notify 全部走 page_allocator，帧/事件/日志等小分配反复 VirtualAlloc。③ 模板匹配与 OCR 只做单帧缓存，动画期间场景其余区域变化就会重算静态 UI ROI。④ 预览帧 180ms 同步 JPEG 编码（14.4ms/帧）。
  - **改动**：`games/fgo/core/context.zig` 增加跨帧 ROI 像素指纹备忘录（OCR 48 项 + 模板匹配 128 项环形，`ocrText`/`ocrTextBatch`/`rawTemplate` 命中复用，缩放模板淘汰清空匹配备忘录）；`games/fgo/core/battle.zig` unknown 分支弹窗检查按 8/16 tick 节流；`games/fgo/core/detect.zig` 的 findEnemyStatusClose 先 cross/close 模板预检再 OCR；`games/fgo/core/task_interlude.zig` 进战等待先判 fade 并每 4 tick 才做带 OCR 的结算/助战/剧情/弹窗检查，skipDialogue 的 isChooseFriend/结算/离开界面检查降频到 4/12 tick；`framework/vision/ort.zig` rec 默认 intra-op=2（AUTOMATION_OCR_THREADS 可覆盖，0=ORT 默认，1 更省 CPU 但剧情跳过慢约 2.5s）；main/mcp_main/http_server/sse/ui_ws/notify_feishu/feishu_ws/device_mumu 切到 `std.heap.smp_allocator`；`framework/engine/engine.zig` 预览帧节流 180→250ms（4fps）。
  - **同机实测（ReleaseFast、mumu:0、模拟 WS、0 AP 幕间「天之理」，同采样脚本）**：任务 0-106s 平均 **0.505→0.189 核**（总 CPU 53.5→19.9s，-63%）；战斗稳态 **0.397→0.138 核**（-65%）；启动窗口 **0.72→0.27 核**；线程峰值 27→26，OpenCV 线程数默认 1 后降至 21（匹配耗时不变）；工作集 峰值 119→116MB、稳态约 112MB；WS 帧 326→267（节流 4fps）。OCR 单次墙钟平均约 10.8→10.7ms 未变（rec 2 线程在受控启动窗口 CPU 15.4→10.1s、剧情跳过/进战墙钟 18.6/35.6s vs 18.4/35.8s 基本不变）；T1 动画等待 30.0s 与优化前一致。未跑 `zig build test`；其余等待循环节拍、帧缓冲复用、JPEG 编码器替换未动。

- ✅ 战斗选敌防误触状态详情（2026-12-15）：
  - **根因**：`turn.zig` 所有敌位点击走盲点 HP 栏中心，不识别蓝框选中态；`castServantSkillFast` 在覆盖层仍可见时会二次点击已选中敌人，且 `hasSkillSelectionOverlay` 的 cross 与状态详情弹窗关闭叉号同区；`chooseTacticalTarget` 每波首回合也会重点。
  - **改动**：`games/fgo/core/detect.zig` 新增 `probeEnemyTarget`/`isEnemyTargeted`（参考 MaaFgo `战斗_敌人N_选中`：单排 3 敌/双排 6 敌职阶框上尖+左尖亮蓝描边颜色匹配，阈值按 MuMu 1280x720 实拍校准 H170~230/S≥80/V≥150，双 ROI 同时 ≥30/15 像素）；`games/fgo/core/keys.zig` 新增职阶图标点击矩形（MaaFgo ENEMY_POINT/双排选择敌人点位）；`games/fgo/core/turn.zig` 以幂等 `ensureEnemyTargeted` 替换 `tapEnemyRect`：弹窗先关、蓝框已选中直接跳过、未选中才点一次并轮询蓝框确认、误触详情关闭且不重复点击，接入 ClassicTurn/PlanTurn/Turn 技能选敌、御主技能、战前预选与选卡换锁；`waitTurnBeginFast` 增加状态详情关闭；`framework/protocol/mcp.zig` 新增只读 `enemy_target_probe` 校准工具（docs/mcp.md 同步）。
  - **验证**：Zig 0.17.1 `zig build` 双目标通过；按单元测试纪律未跑 `zig build test`；未连 MuMu 实机复测（留待设备空闲时用 `enemy_target_probe` 复核并跑多敌战斗日志）。
- ✅ 编队方式与幕间智能编队（2026-12-16）：
  - **编队模式扩展**：`formation_mode` 支持 `""`（沿用旧设置）/ `specified`（直接指定）/ `smart`（攻略优先，按开关回退）/ `auto` / `builtin`（第 10 栏游戏内置自动编队）；新增 `formation_fallback_auto`、`formation_fallback_builtin` 两个回退开关（`games/fgo/core/formation.zig`、`games/fgo/native/task_defs.zig`、`framework/protocol/http_server.zig`、`framework/protocol/mcp.zig`、`task_farm/story/daily/interlude` 透传）。
  - **默认值**：`farm` / `interlude` / `story-push` / `free-quest` / `daily` 重启任务默认 `formation_mode=smart`、`formation_id=1`、两个回退开关 `false`（有效顺序：攻略编队 → 回退编队 1 → 停机告警；HTTP/MCP 缺字段时同默认，显式空串仍为沿用旧设置）。
  - **幕间智能编队数据**：`games/fgo/tables/quest_strategies.json` 34 条幕间规则补入 20 条 `formation` 推荐编队（复用 5 套现役从者/礼装模板：红卡泛用/蓝卡充能/绿卡单体/生存/单体 Boss）；14 条受限/单挑/强编规则标记 `formation_skip=true`，运行时受限编队/自动编成场景也跳过编队写入；`dev/validate_quest_strategies.mjs` 增加 `formation_skip` 布尔校验与从者/礼装 ID 存在性检查。
  - **前端**：`FormationSettingsBlock` 提供 5 种编队方式、动态指定/回退标签、两个回退开关与有效顺序预览；`mockData`/任务选项同步默认值。
  - **验证**：`node dev/validate_quest_strategies.mjs` 通过（139 条，0 错误/0 警告）；`zig build` 通过；`cd ui && nsh check` 通过；未跑单元测试（按纪律）；未做真机复测（需先生成真实库存 `inventory-scan`）。

- ✅ 构建从者库实机跑通与库存生成（2026-12-16）：
  - **修 bug**：`games/fgo/core/task_scan.zig` 的 `rowOrigins` 曾用 `defer` 释放返回的 origins 切片，导致 ReleaseFast 扫描崩溃 / Debug 识别 0 人（首屏未识别）；改为 `errdefer`。`prepareList` / `prepareEquipList` 适配当前国服筛选面板（打开面板后刷新帧再判定，重置后直接决定，去掉旧版「全部」筛选条/分类页签依赖）。
  - **实机生成**：MuMu `mumu:0` 运行 `inventory-scan` 完成，输出 `servant_inventory.json`（139 名已识别从者，72 页，`scan_complete=true`）与 `servant_inventory_equips.json`（166 件礼装，86 页，`scan_complete=true`）；`/api/formations` 库存状态 `servants_ready/equips_ready=true`，编队与幕间攻略用到的 17 名从者/15 件礼装均在库。
  - **状态**：ReleaseFast `automation-server.exe` 运行中（60715，mumu:0，任务已停止，游戏回到 Ordeal Call 地图界面）；单元测试按纪律未跑；真实幕间智能编队战斗仍待验证。

- ✅ 幕间智能编队实机验证与写入修复（2026-12-16）：
  - **实机验证**：MuMu `mumu:0` 以默认 `smart`（回退指定编队 1）连续跑通「间隙中窥见的过去之碎片」「这不是迷路」「她眼中的世界」「能做到吗?」「此等辉煌为何人」等多场幕间（0 AP，战斗胜利并正常结算/自动撤退）；用临时调试规则触发「此等辉煌为何人」攻略智能编队，编队栏 10「智能编队」完整写入成功（`编队应用成功（COST 110/112）`/`编队已写入游戏编队栏 10`），并按攻略规则开战获胜（临时规则已还原，校验 139 条 0 警告）。
  - **修 bug（`games/fgo/core/formation_ui.zig` / `context.zig`）**：① 从者列表改为同帧遍历全部 `servant_face` 变体取最低分，点选后未返回编辑页则尝试次优候选（604200 命中 f_6042003 score 0.088；玛修 800100 命中 f_8001600/f_8002000 score≈0.17，修复此前误点已编入卡/放弃整套编队）；② 列表回顶改为拖动右侧滚动条（滑块/签名兜底），扫描按滑块到底提前收口；③ 编队页按钮阈值 `th` 0.14→0.06，修复礼装选择页蓝色按钮（score≈0.12）被误判为编辑页「决定」导致放弃提交；④ 礼装找不到仍告警留空继续。
  - **修 bug（`games/fgo/core/battle.zig`）**：`safe` 档（`force_safe` 规则默认）战斗胜利后遇「牵绊等级提升」全屏插页不点推进提示导致卡死；改为所有档位都按 `findScreenAdvanceHint`/`hasTapHint` 推进（新构建已含，待下次 safe 规则战斗实机复验）。
  - **遗留**：礼装 `9403990`（名侦探芙尔摩斯）在编队 1/8/10 中持续告警留空——库存扫描在库，但当前账号礼装列表极长（约 70+ 屏），扫描已滚动到底仍未命中，疑在灵基保管室或因步长跳过，待查。

- ✅ 战斗提示页探测降频与技术日志开关（2026-12-16，CPU 优化）：
  - **定位**：单场 122s/4 回合战斗「战斗胜利 [总=122326ms 回合=4 | 抓帧=820/3610ms ocr=2752/47124ms 点击=161]」，其中 battle.zig unknown 分支每拍执行 hasTapHint()（1 模板 + 5 路 OCR：tap_hint_low/tap_hint/reward_title/power_up_title/power_up_subtitle）占 43.5s（占该场 OCR 92%）；普通演出帧每次探测约 94ms，2 线程 ORT 推理使 CPU 持续高占用；另每次 match/OCR 写一行 [match]/[ocr] 日志，普通战斗约 1.5 万行/10MB 并逐行 flush。
  - **改动**：① context.zig refresh 新增 16×9 网格采样运动量 frame_motion（frameMotionCells/frameGeneration），供战斗区分静止插页与动画帧；逐次 [match]/[ocr] 日志默认关闭，AUTOMATION_RECOG_LOG=1 可恢复（detect.zig 充能连通域 match 日志同步门控）；② detect_interlude.zig 拆分 hasTapHintBottom（模板 + 底部 2 路 OCR）与 hasTapHint（含 3 路标题/副标题 OCR 兜底）；③ battle.zig unknown 分支提示探测改为门控：同一帧只探测一次；低运动/静止帧（≤4/144 格变化）350ms 间隔走完整探测；高运动动画帧 fast 800ms / safe 1100ms 仅查底部提示，每 3s 仍做一次完整标题 OCR 防「牵绊等级提升/强化」等底部被遮页漏检；战斗胜利后补「提示页探测统计: 次数/命中」日志。
  - **实机验证（ReleaseFast，mumu:0，0 AP 幕间）**：绝望性的过去与希望性的未来 113.6s/3 回合战斗 ocr=502/6253ms（优化前同量级战斗 2000~4000 次 / 35~70s），提示页探测 85 次命中 1 次并正常推进结算；随后 109.2s/3 回合战斗 ocr=518/6825ms、探测 87 次命中 0，结算正常。战斗窗口进程 CPU 增量约 6.1s/45s ≈ 0.135 核（另 60s 窗口 9.2s ≈ 0.153 核）。
  - **边界**：单测按纪律未跑；仅 zig build -Doptimize=ReleaseFast 编译验证；未改 UI；新增 AUTOMATION_RECOG_LOG 默认关闭（排查识别明细时显式开）。

- ✅ 强化类三任务对齐 MaaFgo 设置并整合社区做法（2026-12-16）：
  - **设置**：enhance 新增 servant_mode(link/all/current，默认 link)、exp_bonus、tidy_giftbox 礼盒补领(+mail 子项)、stop_at_cap、material_mode(auto/manual)+星级开关+include_fou、目标等级留空按稀有度满级；skill-up/append-skill 新增 mode(all/custom)+逐槽目标(0=关闭/不解锁)+check_only 只读检查；旧键全兼容（无 servant_mode 时按 servant_id 有无迁移 all/current）。三入口解析（HTTP/WS/MCP）与 tasks.zig 同步，UI 新增图鉴目录搜索选择器（名/编号/ID+星级/职介过滤，选中自动填满级目标），mockData 同步并修正 implemented 骨架标记。
  - **执行**：task_enhance 选人三模式（current 先清预选素材且确认清空才喂）、EXP 加成同名卡字样门控、多尺寸头像匹配；突破完成不再 break（stop_at_cap 除外）；狗粮耗尽可调 task_mail.run 补领后恢复（上限 10 轮）；manual 选材在密排网格逐格 OCR 只点允许星级种火（芙芙需显式开启），已选计数校验；技能逐槽小结、每升恰好 +1 校验、锁定槽按解放策略跳过/解放。
  - **密排统一**：新增 Context.ensureDenseList（左下角图标大小按钮双状态模板确认、不识别 fail-closed）；formation_ui/bond_fill 选择列表由大图标翻转为密排（多尺寸回退匹配）；task_scan 保持既有小图标逻辑；task_mail 礼物盒入口 best-effort 切密排并告警（OCR 列位待复核）；enhance 新模板 bond_fill/icon_scale_dense、enhance/clear_all 裁自用户截图。
  - **验证**：zig build（0.17.1，临时前缀）通过；nsh check 通过；自起临时实例 60716 冒烟 /api/tasks 三任务新选项齐全；nsh test 4/5 通过（设置弹窗居中 1 项失败经 stash 对照确认基线既存）。单测按纪律未跑。
  - **遗留（真机校准）**：密排网格几何与各星 matching 尺寸、礼物盒密排后 OCR 列位、EXP 字样 OCR、手动选材格位与名字 OCR、link 模式星级/职介过滤面板点击、补领后回强化页导航，需 MuMu 空闲时逐项校准。
- ✅ UI spawn 拉起后端（2026-12-16，PLAN 3.3 落地验证）：store.ts 新增 ensureBackendSpawned——桌面运行时先探测 /api/status，不可达时 spawn zig-out/bin/automation-server.exe（-addr/-templates/-ocr 绝对路径、cwd 仓库根优先），stdout 监听端口与 UI 配置对齐（顺延端口自动 reconnect）；可达则 attach 手动后端，失败退 Mock 并告警。nsh.json 声明 process.execute 精确路径授权 + fs.write 仓库根（`import ... from "process"`，nsh check 通过）。实机验证：nsh run ui 后 automation-server 作为 host 子进程监听 60715，/api/version 正常。EXE 绝对路径为本机开发构建专用，打包时改为同目录解析。同轮修复：spawn 后 UI 仍停 Mock——NSH websocket 连接需 capabilities.network.hosts 授权（原仅声明 http 端口，connect 恒 ERR_ACCESS_DENIED）；补 hosts:[\"127.0.0.1\"] 且 spawn 监听行触发 refreshRealData 后，host 与后端 WS 已建立。此后又发现标题栏与首页连接行的 “Mock” 是写死占位文案（从未绑定 backendMode）导致真实模式下仍显示 Mock，已改为实时/后端标签。
- ✅ 前端任务全量接入（2026-12-16）：核对引擎分发 24 任务均有真实线程（story-push/free-quest 共用 task_story、formation-import 已接），同步 mockData——8 个误标骨架任务（inventory-scan/story-push/interlude/free-quest/mail/infinity-pool/lottery/bond-fill）改 implemented:true 并按后端 tasks.zig 定义对齐 name/group/description/options（interlude 补齐至 20 项、inventory-scan 补 scope/equip_filter、free-quest 补 battle_profile/config、bond-fill 补 max_fills/output），新增 formation-import 条目；store 初始日志与 App.test 计数同步为 24/24。此前 implemented:false 会经 mergeRealTasks 保留并被 startTask 守卫拦截，8 个真实任务在 UI 里无法启动，本次一并修复。同轮接首页真实数据：今日挂机由真实任务结束沿计数（进入真实模式归零，applyRealStatus 跟踪 task_id 有→无沿并写上次任务小结），从者灵基改读 /api/catalog/servants 已拥有数（139/476，任务结束与进真实模式时刷新），AP 卡 Mock 标签改按 backendMode 显示（体力/果实后端无数据源，仍为资料手动维护值）。
- ✅ 终端体力/御主等级探测与果实持有数顺读（2026-12-16）：借鉴达芬奇工房 cn_terminal_hud（MIT）区域与解析——体力条区 [166,644,256,54] OCR 分数（带标签优先、上限 20..400 排除风暴罐）、等级区 [205,601,192,49]（上限 100..300）；后端 engine.probeTerminalHud fail-closed 探测（连设备/任务结束自动、WS probe_ap 手动），Status 新增 ap_current/ap_max/master_level/apples_*（-1 未知，DTO 与 types.ts 镜像）；吃苹果 eatApple 选中时顺读详情区持有数 [775,120,200,47]（借 MaaFgo 苹果接续）存缓存。首页 AP/等级/四种果实优先显示真实值，无数据回落手动资料，AP 卡加「刷新」。实机初验：probe_ap 通路正常，当前游戏在从者强化选素材页（非终端）正确返回未知。校准结果（2026-12-16 实机，MuMu 终端主页）：御主等级四策略多轮探测稳定读到 142；体力条裁剪多倍率放大（×2/×3/×4/原生）+ 无斜杠数字拆分回退，AP=21/22 时可读（22/140），AP=23 时「23/140」被 v4 模型确定性读成 23h40（斜杠变 h 且丢 1）解析 fail-closed 回落手动资料——尽力而为、随数值字形波动，首页「刷新」可手动重试；果实全量读取需开弹窗逐个选中+下半段滚动（未做独立探测，仅清体力弹窗顺读选中那一种）。另修 UI 状态同步：WS 事件线程遇瞬时错误不再退出（重试）、probe_ap 结果直接写状态并回拉 REST，避免首页体力停在旧快照。附带修复：仓库 assets/ocr 原为空目录，UI 拉起的后端 OCR 一直未加载——已补入 PP-OCRv4 det/rec 模型、字典与 onnxruntime.dll（1.17.1；模型来自 PaddleOCR（Apache-2.0））。

- ✅ 从者选择弹框（2026-12-17）：强化选人由内嵌列表改为 CenteredDialog 弹框——脸图网格（本地 servant_face）+ 点选立绘预览 + 确认选中（自动填满级目标不变），触发按钮显示已选者脸图与名字，新增拥有状态过滤；编队 FormationPicker 同换真实脸图（从者/礼装），FormationCard 的 SafeImage 抽为共享组件（主图→脸图→首字三级回落）。立绘资源全部本地化：games/fgo/tools/download_cards.mjs 从 Atlas Academy JP CharaGraph（ascension 1）下载 476 骑源图（games/fgo/assets/cards-src，.gitignore 忽略），games/fgo/tools/convert_cards.ps1 转 360px JPEG q85 落 games/fgo/cards/（共 23.2MB，0 失败）；后端 /api/catalog/image 新增 kind=servant_card 只读本地文件（id 须在图鉴表内、非法/穿越 id 回 404），运行时零联网显示。实测：1001000 立绘 200=image/jpeg 54215B 与本地文件一致、脸图端点不受影响、设备已连；nsh check 通过。遗留：立绘为 JP 一线美术（与 CN 绝大多数一致），弹框视觉待用户目测。
- ✅ 技能强化自动选人与执行实机跑通（2026-12-17）：
  - **眼部特征选人**：`games/fgo/core/servant_face.zig` 按 MaaFgo 眼/面部区域特征（相对 158 格内区 → 48×38 彩色减均值 + L2 + 余弦；阈值 0.88 / margin 0.12；真机校准：128px 密集格 0.9679、158px 大图 0.9864，其他从者 ≤0.49）；`core/task_enhance.zig` 的 `selectServant` 改眼部特征滑扫定位目标格（密集 6 列 x=80+156c，y 步进 2 后逐像素精化），保留选中页 HP/ATK 数值配对核验；`mcp.zig` identify_servant 默认 prefix 改回 `servant_face_cn/` 并注明传单个头像格 ROI。
  - **导航/执行修复**：① `enhance/notice_close` 白色字芯模板会假命中「从者强化/技能强化」标题导致 25s 死循环；改为在已知页面分支之后用紧阈值 0.02 直点命中中心。② `enhance/upgrade_btn` 全屏搜会在顶部渐变误命中 (464,61)；强化按钮限右下 ROI `(1000,600,260,100)`，并用置灰态模板 `enhance/no_material`（真机 0.001 vs 可用 0.45）识别「所需道具不足」。③ 技能槽素材不足时记录原因并继续下一个技能，不再令整个任务失败。④ `engine.zig` 修复 HUD 探测线程与 connect/start_task/deinit 并发释放旧设备指针导致的 UAF/退出崩溃（探测槽原子门 + 等待退出；MCP 正常退出码 0）。
  - **实机执行**（摩根 704000，skill-up mode=all target_level=10）：从技能强化选择列表经眼部特征选中目标（0.980）→ 数值配对核验通过 → 自动强化 16 次：技能1 1→7/10、技能2 1→6/10、技能3 1→6/10；随后三槽均因「所需道具不足」停在 Lv.7/6/6（禁断书页持有 0，7→8 需 10 等）。QP 1,589,973,421→1,562,773,421。**未达 10（素材不足，非代码故障）**；9→10 还需传承结晶，补素材后重跑即可续升。
  - **账号状态**：从者选择列表筛选已从 ★5+狂战士 经「回到初始设定→决定」恢复全部（持有从者 310/1000），列表保持密排视图；游戏停在摩根技能强化页。单元测试按纪律未跑。

- ✅ 整理从者详情 roster-scan 全量落地与优化（2026-12-17）：
  - **进池/筛选**：`prepareRosterList` 重置筛选 → ★5/★4 → 种类=从者 → 决定（排除经验值/芙芙）；筛选面板改为底部按钮条 ROI 内双模板严格阈值（真面板 reset≈0.024 / confirm≈0.005，列表页「返回」假命中≈0.06 会误触返回）；`enterInventory` 按实测收紧阈值并改顺序（formation 0.05、servant_list_entry 0.03、menu 0.03；formation 真≈0.002/假≈0.15、entry 真≈0.003/假≈0.07、menu 真≈0.002/「关闭」假≈0.057），修复主界面/抽屉/编成菜单误点。
  - **列表与详情**：每视口一次 `rowOrigins+stableHits` 缓存坐标，详情返回单卡头像特征锚点校验（id+±5px），失配重识别当前视口去重续扫；`finerHit` 增加特征区亮度 sd≥30 拒绝底部半行空列（空列≈11~25、真卡≥39；修复空列误命中兰斯洛特 700200）；同 id 重复副本取行优先靠前（等级降序=更高等级）副本，输出按唯一 id；到底判定改为滑动前后 refresh 帧签名比较连续两次不变（修复缓存帧未刷新/滑块底 690<705 导致提前结束或永不收口）。详情页读到宝具等级即停（4~7 步），MuMu `swipeHold` 终点按住 110ms，步进 480px；面板 OCR `AreaFilter.skip_wide_short` 跳过 rec 宽正文行（W=48*w/h≥900）保留标题/标签/数值；`readDetailLevel` 3 ROI + `fallbackLevel`（前导 1 丢失还原 100+）；宝具标签误读走「能量条/最大值100%」窗口 `N/5` 兜底 + 2x 放大 OCR 重试；解析「开放条件：灵基再临突破第 N 阶段」标记 `skills_locked`，未解放槽 null 合法，仅已解放槽缺口才自动重开补扫一次。
  - **断点/输出**：每名原子写 `<output>.checkpoint.json`（含 `skills_locked`），启动恢复已完成 id 跳过，成功后删除；输出附 `skills_locked`、`with_skills`（按已解放槽校验）与不完整告警。实测 test16→test18 恢复 20 名仅补扫 4 名逐字段一致；全量 81 名断点续跑补出 2 名后续页从者（尼托克丽丝/超人俄里翁）。
  - **全量结果**（`servant_details.json`）：`count=83`（★5 24 / ★4 59，唯一 id，`scan_complete=true`，pages=8）；`with_level=83`、`with_np_level=83`、`with_skills=83`；45 名低练度从者存在未解放持有技能槽（null + `skills_locked=true`），宝具分布 Lv1=51/Lv2=10/Lv3=10/Lv4=6/Lv5=6。单名 `roster perf` 4.1~5.8s（OCR≈0.4~0.5s/步），首次全量约 6~7 分钟，断点续跑/全量校验遍历 8 页约 40s。二次校验（83 名检查点重跑遍历）无新条目且 servants 逐字段一致；旧 `servant_inventory.json`（2026-12-16，74 名 4/5★）与本轮差异：新增识别 10 名（含摩根/阿尔托莉雅·卡斯特/超人俄里翁等），旧库「卫宫〔Alter〕」(201600) 未在本次列表出现（旧库该条 score 仅 0.585 且本轮格位日志无该 id，疑旧库误识别或已不在仓库）。
  - **模板/文档/清单**：新增 `inventory/detail_tab_ability.png` 并登记 `SOURCES.md`；`docs/mcp.md` 补 `ocr_area` 与断点说明；`docs/servant-recognition.md` 第 5 节；`games/fgo/tools/roster_report.mjs` 从 JSON 生成可读清单 `docs/servant-details.md`。单测按纪律未跑，仅 ReleaseFast 编译验证。

- ✅ 清理纯 Zig 模板匹配实现（2026-12-17，用户定版：生产只用 OpenCV shim）：
  - `framework/vision/vision.zig` 移除纯 Zig 模板匹配（`matchTemplate`/`matchTemplateBruteForce`/`matchScoreAt`/`findCenter`/`scoreAt`/`search`）、`Template.sum_sq`/`computeSumSq` 及对应测试辅助与单测；保留 RgbaImage/Rect/Template、模板构造/释放、`toNormalized` 与单测用缩放参考实现。
  - 调用点清理 `framework/vision/templates.zig`/`games/fgo/core/detect.zig`/`games/fgo/core/mystic_code.zig`/`framework/vision/opencv_shim.zig`（移除 sum_sq 预计算）；删除 `dev/bench_match.zig`，`dev/bench_perf.zig` 移除 purezig 匹配基准项与注释；`framework/vision/opencv_shim.zig` 注释改为生产唯一后端（缺失 fail-closed，无纯 Zig 回退）。
  - 文档同步：`AGENTS.md`、`docs/opencv-trim-integration.md`、`docs/best-practices.md`、`docs/performance-optimization.md`、`third_party/opencv-shim/README.md`、`third_party/README.md` 移除纯 Zig/SIMD/标量匹配与回退说明，统一为 OpenCV shim 单一路径。
  - 验证证据：`zig build --prefix <临时目录>` 全量构建通过（automation-server/automation-mcp 等）；`dev/devbuild.ps1 -Target mcp` 编译通过（install 阶段因运行中的 automation-mcp.exe 占用被拒，非代码错误）；按单元测试纪律未跑 `zig build test`。未连真机复测。

- ✅ 线程栈精简（2026-12-17，内存优化）：Zig `std.Thread.spawn` 默认栈 16 MB；Windows 上 Zig 将其作为 StackCommit 传给 NtCreateThreadEx，整段立即提交（实测每个 worker 线程占 16 MB 私有提交，常驻 6 线程约 96 MB、任务期 8 线程约 128 MB）。将全部 spawn 点改为 1 MB：`framework/engine/engine.zig` 统一 `worker_spawn` 配置（HUD 探测/预览/通知/任务线程等 24 处）、`games/fgo/core/context.zig` 匹配池 worker、`games/fgo/host/server_main.zig` HTTP 连接线程、`framework/notify/notify.zig` worker、`framework/protocol/ui_ws.zig` WS 事件线程、`framework/notify/feishu_ws.zig` 会话线程、`games/fgo/tools/game_assets.zig` 下载 worker。预计常驻私有提交下降约 90 MB。验证：`zig build --prefix <临时目录>` 通过；`dev/devbuild.ps1 -Target mcp/server` 均通过并更新 `zig-out/bin`；按单元测试纪律未跑 `zig build test`，未实机复测（每线程栈 commit 待下次后端启动用 TEB/VirtualQueryEx 扫描确认）。

- ✅ 复查内存：修复 std.Io.Threaded 栈默认值（2026-12-17）：启动后实测发现 Zig start.zig 传入的 `init.io`（std.Io.Threaded）工作线程仍用默认 16 MB 栈，9 个 worker 占 144 MB；`games/fgo/host/server_main.zig`/`games/fgo/host/mcp_main.zig` 入口新增 `shrinkStdIoStack` 将 `Threaded.stack_size` 降为 1 MB。自启 `automation-mcp` 空载实测：私有提交 247.1 MB → 112.5 MB、线程栈提交 147.4 MB → 12.7 MB（0 个 16 MB 满栈），WS 约 106 MB；已用 devbuild 重建 mcp/server。
- ✅ 模板缓存优化（2026-12-17，内存/CPU）：
  - **缩放模板缓存重构**：`matchResized` 不再 `TemplateStore.load` 常驻基础原图（原实现先 `load` 常驻 rgb/mask 又 `loadImage` 再解码一次，扫描类任务会把数千张头像/礼装原图永久留在内存）；改为按 `(name,w,h)` 哈希 key 直接 `loadImage` 单次解码缩放，基础模板不入 `TemplateStore`。`ResizedCache` 由 512 项 FIFO 线性扫描改为 **32 MB 字节预算 + 512 项上限 LRU**，Find O(1)（name/w/h Wyhash）。
  - **局部失效**：缓存项淘汰时调用 `Context.forgetTemplate` 仅移除引用被淘汰模板的帧匹配缓存与 `match_memo` 项，不再清空全部帧缓存/Memo 误伤其他模板（指针地址复用前已解除引用）。
  - **prepared-only**：缩放模板首次建立 OpenCV prepared 句柄后调用 `vision.dropTemplateRaw` 释放 CPU 侧 rgb/mask（`opencv_shim` 的 match/scoreAt/countComponents 允许 prepared-only，旧 DLL 回退路径仍检查 raw 长度），缩放缓存单模板内存约减半。
  - 验证：`zig build --prefix <临时目录>` 通过；`dev/devbuild.ps1 -Target mcp/server` 均通过并更新 `zig-out/bin`；按单元测试纪律未跑 `zig build test`，未实机复测；基础 `TemplateStore` 仍为无界懒加载（未做任务级清理，常用 UI 模板量小，后续按实测再定）。

- ✅ CPU/内存二次优化：P1+P2（2026-12-17）：
  - **OCR 懒加载**：`Engine.initOcr` 只记录模型目录，`Engine.ocr()` 返回懒代理，首次实际 OCR（任务/HUD/MCP ocr）才创建 `OrtOcr` 并加载 ORT；无设备空闲的 `automation-mcp` 私有内存从约 112 MB 降至约 27 MB，线程 17→10、栈提交 12.7→6.0 MB（自启实测）。
  - **std.Io worker 限流**：`shrinkStdIoStack` 同步把 `async_limit`/`concurrent_limit` 限为 2（默认 CPU-1 会常驻多个 1 MB 栈 worker），覆盖 `std.process.run` 双管道读取且大幅减少常驻线程。
  - **基础模板 raw 释放**：`Matcher.prepareTemplate` 成功建立 prepared 后调用 `vision.dropTemplateRaw` 释放 CPU 侧重复 rgb/mask（旧 DLL 无 match_tmpl 时保留）；`Template.raw_pinned` + `TemplateStore.loadPinned` 为礼装 NCC 的 22 个模板保留 raw。
  - **HUD 探测收敛/日志降噪**：自动探测（连接/任务结束）只跑 1 轮、手动 `probe_ap` 保留 3 轮；逐次未解析日志仅 `AUTOMATION_RECOG_LOG=1` 输出；日志文件写入改 `writePositionalAll` 省每行 seek/flush。
  - **小 CPU 修正**：`textBatchLocked` 去掉整块 rec 缓冲冗余 `@memset`（同宽分组 fillQuad 写满）；`support.ceStripeNcc` 改单趟累计统计量（等价 NCC，少一趟采样遍历）。
  - **P2 帧路径**：OpenCV shim ABI v5 新增 `ocv_resize_flipped`（倒置源帧缩放后原地翻目标行，合成图 64×40/320×180/1280×720/2560×1440 对拍与 flip+resize 逐字节一致）；`MuMuDevice` 去掉常驻 `buf`（2560×1440 约 14.7 MB），capture_display 直接写调用方 dst，新增 `screenshot_raw_into` vtable，Context.refresh 走 raw+resize_flipped，省每帧 14.7 MB 全帧翻转拷贝；旧 DLL 或 ADB 路径回退原逻辑（MuMu `screenshot_into` 也改为直接抓取+原地翻转，同样省内部 buf）。已重编 `prebuilt/automation_opencv_shim.dll`（5.62 MB，abi=5）。
  - 验证：`dev/devbuild.ps1 -Target mcp/server` 通过；MCP 初始化/status/list_devices 实测空闲私有 26.9 MB；连接 mumu:0 后 HUD 探测触发懒加载，frame_info/match 正常（raw 路径）；按单元测试纪律未跑 `zig build test`，未跑完整战斗任务。

- ✅ 幕间编队识别全面彩色特征化 + 幕间入口/受限编队修复（2026-12-18）：
  - **编队特征识别**（`games/fgo/core/formation_ui.zig`）：移除旧灰度 48×48 SQDIFF 与 `servant_card_cn`；从者选择列表改为 8 列眼部特征滑扫（`servant_face` 48×38 彩色余弦，格原点 x=90+140c、格 128，y 步进 2 后逐像素精化，阈值 0.72；同名多副本不用 margin 拒绝，点选后编辑页 NarrowFigures 复核），礼装列表改为 8 列横带特征扫描（`equip_face` 48×20，x=106+140c、w=110 h=42，阈值 0.82，筛选后扫描）；确认/编辑页槽位复核改为 NarrowFigures 185×184 vs 实机 `(slot.x,slot.y+65,185,184)` 与 equipfaces_cn vs `(slot.x,slot.y-1,187,85)` 彩色余弦（阈值 0.62），替换后逐个复核并在提交前全槽最终复核。COST OCR 加 3 次重试与原文告警。
  - **实机验证**（MuMu `mumu:0`，`formation_mode=specified, formation_id=1`）：首轮逐槽命中并写入（从者 0.837~0.991、礼装 0.866~0.970，提交前 5 槽复核全通过，COST 112/112）→ `编队已写入游戏编队栏 1`；第二轮 5s 内 9 项识别全一致并跳过写入（`编队栏 1 已是目标编队「红卡主力·U奥尔加」，跳过写入`）。因原编队 1 总消耗 125>112，经 `set_formation` 将 6 号位玛修（16 费）换为 1★ 阿斯忒里俄斯 700900（3 费），保留 4 名主力与 4 张礼装（备份在原临时目录 `formations_backup_before_slot6.json`）。
  - **受限编队页**：实测「编成限制/请将阿维斯布隆设置为首发队员」页与「受限/队伍确认」页 OCR 读空：前者误入编队写入失败，后者虽命中配置变更模板但无编队栏号导致 `switchTabVerified` 失败。新增 `bond_fill/编成限制.png`（140×35，金色标题，实机 0.006）与 `bond_fill/编队限制.png`（112×30，卡片徽标黄字；离线对拍两受限页 0.0000/0.0006，其它页面 0.2198~0.4379），`hasRestrictedFormationBanner` 模板优先；任务跳过编队写入并沿用固定 NPC 编队，实机 3 回合胜利并结算。
  - **幕间地图判定**：新增 `chaldea_gate/前往幕间物语.png` 透明 mask 模板（仅含深蓝文字/图标与暗描边，避免亮底在白屏误匹配；离线 OpenCV 对拍：地图源图 0.0000@(12,100)，受限编队/战斗/幕间总列表 0.3822/0.4068/0.2885，阈值 0.08），`detect_interlude.isOnMap` 改为严格要求该模板命中并删除行/绿卡宽松判定；`backToList` 的返回列表点击改用模板命中中心。标题/入口/列表/地图均以模板为主，不再用 OCR 判定入口。
  - **验证备注**：按单测纪律未跑 `zig build test`；`dev/devbuild.ps1 -Target mcp` 通过；已重启 `games/fgo/tools/watch_supervisor.mjs` 持续自动刷幕间。
  - **固定助战/无栏编队确认页**（`detect_interlude.isFixedSupportFormationPage`）：连续刷幕间途中遇到「双人战」（仅 2 名固定 NPC 助战、`变更配置` 为灰色不可用，OCR 标题「→双人战」、徽标「出击成员固定」）导致 `applyLineup` 报 NotAtFormationPage 停机；新增识别：标题/徽标 OCR 文字证据 + 结构兜底（`battlebegin` 命中且 `bond_fill/config_change` 在 0.15 宽松阈值下也不命中；离线对拍双人战页 config=0.383/begin=0.0055，正常确认页 config=0.017/begin=0.0055，编辑页 begin≥0.27），`hasRestrictedFormationBanner` 命中后跳过编队写入直接开战；同页型「仅限先发/限定3骑出击」也命中并跳过写入，实机连续 3 场均胜利后恢复普通编队比对与战斗。
  - **无栏号特殊编队页兜底**：再遇「仅限先发」页 OCR 偶发读空导致漏判受限、进入 `applyLineup` 后 `switchTabVerified` 因顶部无 1..9 栏号而报 TabSwitchFailed；`isFixedSupportFormationPage` 增补标题关键字「仅限先发」与结构兜底（`battlebegin` 在场且 `teamindex` 栏号模板在 (452,34,376,28) 不命中；离线对拍：仅限先发页 config=0.017/begin=0.0055/teamindex=0.147 miss，受限确认页 config=0.017/begin=0.0055/teamindex=0.153 miss，正常确认页 config=0.017/begin=0.0055/teamindex=0.0135 hit），命中后直接跳过编队写入开战。
  - **OCR arena 回收优化**（`framework/vision/ort.zig`）：PP-OCRv4 rec 默认 BFC arena 按历史峰值保留（实测真实幕间列表 `rowText` 4×335×36 批识别即把 ORT 私有内存 41→92MB）；给会话创建 `OrtRunOptions` 并配置 `memory.enable_memory_arena_shrinkage="cpu:0"`，`runBatch` 传入该 RunOptions，`releaseSession` 释放；API 缺失/配置失败仅告警不阻断 OCR。真实场景对照（真实战斗帧+项目 ROI）：默认稳态 93.5MB/2298ms，shrink 稳态 42–49MB/2311ms，`DisableCpuMemArena` 37.7MB/3660ms(+59%)，仅关 mem pattern 无收益(93.1MB/2312ms)，关 arena+mem pattern 34.6MB/5536ms。

- ✅ 静态 UI OCR → 字芯/描边 mask 模板（2026-12-18，用户定版规范落地第一批）：
  - **规范**：AGENTS.md 新增「识别纪律（2026-12-18 用户定版）」；docs/best-practices.md 4.1~4.3 与反模式更新；games/fgo/templates/README.md 新增文字模板 mask 规范及 31 张新模板来源/裁剪/正负样本分数/阈值登记表。
  - **共享/幕间链路替换**：detect.zig（战斗菜单标题/开关、技能确认标题、战斗结果、助战选择、宝具封印、结算推进提示、编队助战位）；turn.zig（战斗菜单三行设置标签模板）；task_farm.zig（结算好友结束/请点击游戏界面/牵绊·等级提升/下一步/isSettling）；task_interlude.zig（撤退确认与撤退完成、通用关闭/退出/取消、好友结束、管理室、受限弹窗关闭中心）；detect_interlude.zig（教学前进、先发成员不足与双按钮关闭、固定编队徽标/结构兜底、编制限制弹窗、空助战位、助战标题、返回、跳过排除、点击提示/标题、加载中、列表/剧情外无静态 OCR）；support.zig（返回按钮模板）；formation_ui.zig（空助战位模板）；navigate.zig（atSupport 模板）；battle.zig（动画跳过提示走 hasSkip）。
  - **其他任务静态点**：task_bond_fill（筛选 ALL）、task_enhance（onTapHint 字芯模板、移除已选人页重新选择 OCR 兜底）、task_daily（召唤页判定/入口抽屉纯模板）、task_mail（礼物盒界面/筛选面板/领取确认按钮）。
  - **对拍摘要**：新模板正样本 score 多为 0.000~0.03（最大 0.067）；负样本最小分：support/header_select 列表页 0.0816（实机正样本 0.0024，thr 0.05）、settle/result_title_text 列表页 0.1627（正 0.0054/0.0061，thr 0.10）、settle/tap_hint_core 动画帧 0.2267（正 0.000~0.030，thr 0.10）、battle/setting_* 动画页 0.221（正 0.000，thr 0.10）、popup/friend_end_text 合成正 0.0000/负 0.797（thr 0.10）、settle/quest_abort_yes_text 合成正 0.0000/负 ≥0.266（替换旧整块白胶囊避免胜利结算误命中）。
  - **验证**：按单测纪律未跑 `zig build test`；`zig build dev-mcp -Doptimize=Debug --prefix <temp>` 与 `zig build --prefix <temp>` 均 exit 0；`dev/devbuild.ps1 -Target mcp` 重建并重启 `games/fgo/tools/watch_supervisor.mjs`，实机连续完成战斗（02:32:56、02:36:27、02:40:03 胜利）与下一关编队比对/开战，无停机无告警。
  - **待补（无实拍正样本，暂留 fail-closed OCR）**：detect.findEnemyStatusClose 标题、detect.checkSkillConfirmDialog「无法行动」徽标、detect_interlude.hasInventoryFull、support.findGuestNpcCard「客将」；以及 mail/lottery/scan/story_observe/nav_guard 中少量静态标签 OCR，待补录实拍样本后按同样流程替换。

- ✅ 战斗菜单标题 mask 修复与防卡死加固（2026-12-18）：
  - 根因：旧 `battle/menu_title.png`（210×62）把标题上方亮背景裁入 mask（opaque 前 8 行全宽灰白），暗背景战斗中在标题位完全失配（ROI 0.427），却在「撤退」白按钮上误命中（0.035），导致 `ensureBattleSettingsOptimal` 确认不了菜单并残留菜单遮罩，底层「攻击」按钮仍可见使战斗循环把回合数空转（一次重启后 6s/回合涨到 30+）。
  - 修复：按实机战斗菜单帧重裁字芯/描边 mask（164×44，ROI 正 0.0066；关闭菜单后 ROI 负 1.408~1.449）；`ensureBattleSettingsOptimal` 菜单等待放宽到 14×150ms，标题漏识别但命中右上关闭叉号模板时自动关闭恢复；`battle.zig` 回合开始分支先识别并关闭残留「战斗菜单」再计回合；`detect.findTopRightCross` 拆出叉号检测。
  - 验证：临时 prefix `zig build dev-mcp` 与 `zig build` exit 0；`dev/devbuild.ps1 -Target mcp` 重建并重启 watcher：02:52:52 战斗设置核对完成（关/关/开，无误触开关），02:53:42 战斗胜利（回合 2），02:53:52 正常进入下一幕间流程，不再误报「确认关卡中断弹窗」（`settle/quest_abort_yes_text` 生效）。

- ✅ 受限编队自动编队/指定助战修复 + 指令卡封印识别（2026-12-18）：
  - **受限编队（先发成员不足）**：
    - 根因一：`handleRestrictedFormation` 在页面存在「自动编队」按钮时走旧分支，点固定坐标后 `waitFormation` 被弹窗下仍可见的通用 `battlebegin` 模板提前判定成功，随后误报「先发位仍空缺，跳过该幕间」；实机验证应点「自动编队」→「自动编成」确认弹窗 → 队伍编制页「决定」→ 回到队伍确认页（Salieri 助战已编入）。
    - 根因二：跳过受限幕间循环在每次返回后无条件点固定 `confirm_yes`（且不在识别到中断弹窗时点击），随后 `reenterFromHome` 无日志等待触发 stall 并 panic；
    - 修复：`handleRestrictedFormation` 统一优先模板命中「自动编队」按钮中心 → 处理 `hasAutoFormationConfirm` → 处理编制页 `bond_fill/formation_confirm`「决定」→ `isFormationConfirmPage`（`bond_fill/config_change`）复核完成；`tryRestrictedServant` 改为左侧限制面板 det+rec 多行 OCR（单行 rec 多行读空），回助战前仅在 `findQuestAbortConfirm` 命中时点其中心；跳过循环抽成 `backOutToInterludeArea`，仅识别到中断弹窗才点「是」；取消/关闭/确认/中断点击均改用模板命中中心；
    - 模板：重裁 `battle/restriction_members.png`（228×42，白芯 luma≥190 + 暗描边邻接；正 0.000，亮底确认页负 0.1365、编制页 0.1551，旧白芯版 0.012 会误命中），`hasRestriction` thr 0.08；
  - **指令卡封印**：新增 `battle/card_sealed_text.png`（152×42，davinci-workshop MIT CN 实拍 `battle_command_cn_seal.png` 归一化裁剪 (336,484,152,42) 「指令卡封印」白芯+暗描边 mask）；`detect.isCardSealed` 在 `rr(76+257i-6,477,76+257i+158,533)` 内先匹配该模板 thr 0.10（正 0.000/0.010，负 ≥0.159），保留旧 `charasealed`/`cardsealedarts/quick/buster` 作为补充，与卡色无关；
  - **验证**：`zig build dev-mcp -Doptimize=Debug --prefix <temp>` 与 `zig build --prefix <temp>` 均 exit 0；`dev/devbuild.ps1 -Target mcp` 重建并重启 watcher（03:17:29），受限确认页正常进入战斗（03:18:29 战斗开始，设置核对通过）。

- ✅ 飞书自动日志推送（消息卡片，2026-12-18）：
  - **需求**：飞书日志应按每分钟左右检查，有新日志才推送新日志，使用实时消息卡片，限制推送最新的几十条。
  - **实现**：`api.NotifyChannelConfig` 新增 `log_push_interval_s`（默认 60，0=关闭）与 `log_push_max`（默认 30，1..50），UI 设置页同步输入项；`notify.zig` 的 `ChannelVTable` 增加 `tickFn`（Hub 工作线程约 500ms 定时回调，持锁与配置重建互斥）并新增 `LogHooks` / `LogEntry`；`engine.zig` 新增 `uiLogsAfter`（按 cursor 取最新 max 条 UI 日志）与 `attachLogSource`，`main.zig`/`mcp_main.zig` 接线；`notify_feishu.zig` 在 `tick` 中按间隔拉取增量日志，仅 entries 非空时构造 interactive 消息卡片发送（App 走 `msg_type=interactive`，Webhook 走 `msg_type=interactive` + `card`），内容格式 `HH:MM:SS [level] message`，超长按 UTF-8 截断、超预算丢弃较旧行，启动时基线对齐最新事件不补推历史，发送失败保留游标下周期重试；`docs/feishu.md` 补充说明。
  - **验证**：`dev/devbuild.ps1 -Target server` OK（3.6s）；`zig build dev-mcp -Doptimize=Debug --prefix <temp>` exit 0（运行中 automation-mcp 占用 zig-out 未覆盖）；`nsh check` / `nsh build App.tsx` 通过；未跑单元测试，未发送真实飞书消息（待后端重启后观察）。

- ✅ 飞书日志改为「每任务一张实时卡片」原地刷新（2026-12-18）：
  - **需求修正**：日志不能每分钟一直发新卡片，要在同一张实时卡片里刷新；每执行一次任务用一张卡片。
  - **实现**：Engine 增加 `task_run_id`（`startTaskOpts` 递增并登记最近 64 个任务名 `task_runs`）；`UiLogEntry`/`notify.LogEntry` 携带 `run_id` 与 `task_name`，`uiLogsAfter` 一并返回。FeishuChannel 增加当前任务卡片状态（`card_run_id/card_message_id/card_task_name/card_lines/card_dirty`）：按 `run_id` 分组累积最新 `log_push_max` 行；同一任务有新日志时 App 模式用 `PATCH /open-apis/im/v1/messages/{message_id}`（body `{"content": card_json}`）原地刷新，首次仍 POST 并从响应 `data.message_id` 记住消息 ID；卡片 `config` 显式带 `update_multi:true`；任务切换时先刷新旧卡片最后一批日志再新建新任务卡片。拉取后立即推进游标，刷新失败保留 `card_dirty` 下周期重试（不重复追加）。Webhook 自定义机器人不支持更新已发消息，保持重新发卡降级。`docs/feishu.md` 同步更新。
  - **验证**：`zig build dev-server -Doptimize=Debug --prefix <temp>` 与 `zig build dev-mcp -Doptimize=Debug --prefix <temp>` 均 exit 0；`nsh check` 通过；未跑单元测试，未发送真实飞书卡片（待重启后实机观察创建+PATCH 刷新）。

- ✅ automation-mcp 借鉴 ok-script 的 run 管理/产物/技能思路（2026-12-18）：
  - **run_id 与状态**：Engine 新增 `currentTaskRunId` / `isTaskRunning`；`start_task` 返回 `run_id`（复用 `task_run_id`）与产物路径；新增 `run_status`；`stop_task` 支持可选 `run_id`（异步取消返回 `stopping`，不带则保持同步兼容）；状态机 `running/stopping/succeeded/failed/cancelled`。
  - **每次运行产物**：watcher 线程把该 run 的 UI 日志落到 `debug/mcp/runs/<run_id>/run.log`、状态原子写 `status.json`（阶段/进度/错误/起止时间/产物路径）；任务中截图写 `runs/<run_id>/screenshots/`，空闲写 `observations/`；失败/取消终态尝试抓现场图 `last.jpg`；按 7 天保留、每小时最多清理一次终态过期目录（仅纯数字 run 目录且 status.json 有效）。
  - **技能与 resources**：新增 `list_skills` / `get_skill` 工具与 `automation://skills/<id>` MCP resources（内置 `mcp-debug`/`best-practices`/`templates`/`agents-guide` 并扫描 `.agents/skills/*/SKILL.md`），`initialize` 返回调试 instructions 与 resources 能力。
  - **截图与模板重载**：`screenshot` 增加 `width/height/captured_at/cached=false` 与唯一文件名，inline 同时返回元数据文本与图；`reload_templates` 增补 `loaded_count/file_count`。
  - **未照搬**：HTTP/Streamable+token 连接发现、`run_code` 任意脚本执行、`exit_process`、强制 reset_to_start 契约（保持 stdio 零依赖与 FGO fail-closed/付费石纪律）；ok-script 为 Apache-2.0+Commons Clause+附加条款，本改动仅借鉴流程/接口设计，未复制其代码。
  - **验证**：`zig build dev-mcp -Doptimize=Debug --prefix <temp>` exit 0；临时 automation-mcp 走 stdio 实测 `initialize`（含 resources/instructions）、`tools/list`、`list_skills`、`get_skill`、`resources/list`、`run_status` 空记录报错均正常；未连设备跑真实任务（watcher/截图待下次真机调试观察）；未跑单元测试。

- ✅ automation 专用 skills 落地（2026-12-18）：
  - **借鉴 ok-script skills**：工作流优先 + 明确前置检查/边界表/证据闭环/禁止绕过识别与验证纪律；只借鉴组织方式，未复制其文本。
  - **新增**：`.agents/skills/automation-mcp-debug/SKILL.md`（MCP 调试循环/run_status/产物/识别点击与付费石纪律）、`automation-template-authoring/SKILL.md`（来源许可+字芯 mask+正负样本对拍+阈值登记）、`automation-task-testing/SKILL.md`（验证边界表+正负样本+失败证据+不主动跑单测）、`automation-build-env/SKILL.md`（devbuild/ReleaseFast 恢复/运行参数/设备互斥）。
  - **MCP 技能读取加固**：`collectSkills` 返回技能文件绝对路径；`parseFrontmatter` 支持多行折叠 description（zig-tiger-style 等 YAML 块标量）；`list_skills` 实测列出 10 个技能（4 个内置文档 + 4 个 fgo-* + 2 个 zig-*）。
  - **验证**：`zig build dev-mcp -Doptimize=Debug --prefix <temp>` exit 0；临时 automation-mcp stdio 实测 `list_skills` 输出含绝对路径与折叠描述；未跑单元测试。

- ✅ 幕间自动刷取稳定性修复（2026-12-18）：
  - **编队确认页连点**：`detect_interlude.hasTapHint` 在存在返回按钮 / 幕间列表 / 战斗开始按钮时提前返回，避免把队伍确认页底部「请点击想要替换的从者、概念礼装」当作通关提示反复点 `(640,640)`；实机受限编队从命中条目到受限编队日志由约 40s 降至 8s（04:41、04:46 两次验证）。
  - **宝具门控 / 封印**：`isHouguReadyAtCards` 在 NP≥100 且未封印时以 OCR 为准；`hougusealed`/`charasealed` 重制为字芯+描边 mask，阈值 0.30→0.15；单骑 `watcherfromfar(near)side-` 已通过，其余战斗宝具门控日志正常。
  - **旧帧 / 技能目标**：`ClassicTurn.castMasterSkill` 判断技能目标数前强制 refresh。
  - **列表分类 / 扫描**：接受「任务进行」前缀（容忍 OCR 把「度」读成「庭」）；完成判定只看标题带以下（避免标题「终将完成的故事」误判已通关）；结算后仍回列表顶部重扫。实机已连续完成「樱迷」「鬼灯之朱夏」「夜访名家」「题材与○○的问题」「维护善行」及单骑 `watcherfromfar(near)side-` 等，多进度幕间可连续推进。
  - **其他**：OpenCV shim `ocv_set_threads` 加载时先设单线程；编制限制弹窗点击命中中心且最多 2 次；受限编队自动编队 / 剧情强制选项跳过 / 旧帧修复。
  - **未做 / 剩余**：`梦之终结` 3/4 四血条 Boss 战败北已记录跳过，待补强策略重试；其余幕间与 ReleaseFast 构建待继续（用户暂停 watcher 以提交本轮全部更改）。

- ✅ 进程内 QuickJS 任务流程层（Phase 0 + Phase 1 主体 + Phase 2 起步，2026-12-18）：
  - **嵌入方式**：vendored quickjs-ng 0.18.0（MIT，commit `97251ae`，`third_party/quickjs/`，来源/许可证登记在 `third_party/README.md`）；C 引擎 + `framework/flow/quickjs_bridge.c` 编成独立 `flow_quickjs.dll`（约 1.16 MB），由 `framework/flow/quickjs_lib.zig` 按 `automation_stb.dll` 同款 `LoadLibraryExW` 动态加载。原因：主 exe 当前 Debug 自研后端 + 自研链接器不引 libc，QuickJS 直接静态链 libc 会触发 COFF `NAME_EXPORTAS` TODO 并破坏 ~4s 增量构建；DLL 在进程内运行，DLL 缺失/ABI 不匹配时 flow fail-closed，原生任务不受影响。
  - **FlowRuntime**：`framework/flow/{vm,bindings,runner,manifest,registry,native_registry}.zig`；每任务独立 `JSRuntime/JSContext`，内存/栈上限、`JS_SetInterruptHandler` 取消/超时中断；`FlowContext` 提供 `refresh/match/matchAny/waitFor/sleep/tapHit/cancelled/fail/log/runNative`；点击只能传 match 命中 token（一次性，JS 不能伪造坐标）；`match` 对模板缺失/无阈值/白名单不允许全部 fail-closed。
  - **Manifest / capability / 热重载**：`games/fgo/flows/<id>/flow.json`（templates 前缀白名单、native_tasks 白名单、memory_mb/stack_kb/max_run_ms/checkpoint_bytes；未知 capability 键拒绝）；`FlowRegistry` 扫描校验后原子替换，失败保留旧版本；运行中任务持有源码+manifest 快照，新任务生效；MCP 新增 `list_flows`/`reload_flows`，`start_task` 支持 `flow:<id>`，`-flows <dir>` 可覆盖目录（默认 `games/fgo/flows`）。未实现 checkpoint/resume 迁移、TSX Hook 反向调用、类型自动生成（仍手工 `games/fgo/types/fgo.d.ts`）。
  - **模板阈值**：`TemplateStore.metaThreshold` 支持 `<name>.meta.json` 的 threshold（(0,1] 校验、缓存、reload 清空）；flow 阈值优先级为显式参数 > meta > fail-closed；新增 `games/fgo/templates/summon/free_1.meta.json`（0.05，同 task_daily 口径）。`Engine.reloadTemplates` 运行中只挂起请求，`finishTask` 在任务边界执行，避免模板指针失效。
  - **TS 打包**：`dev/build_flows.ts`（Bun.build 单文件 CJS + 包装导出 `run(ctx)`，并注入 fail/matchAny/waitFor 辅助）；`games/fgo/flows/spike_demo/{flow.ts,flow.json,flow.js}`。
  - **混合模式起步**：`framework/flow/native_registry.zig` + `games/fgo/native/module.zig`（server/mcp 启动时注册 `fgo.login`、`fgo.daily-fp`）；`ctx.runNative` 需 manifest 白名单 + 已注册，否则明确报错。目录物理迁移（通用层领域分组、模板与表资源迁入 `games/fgo/`）与第二游戏包 `demo_game` 尚未开始。
  - **验证**：`zig build dev-mcp -Doptimize=Debug --prefix <temp>`、`zig build dev-server -Doptimize=Debug --prefix <temp>` exit 0；增量改 Zig 约 3.7s（DLL 仅首次编译）。临时 automation-mcp（127.0.0.1:16384）实测：流程执行/日志/run_id；超时 200ms 中止；内存上限 OOM 报错；取消含死循环；错误堆栈消息完整；阈值白名单、模板白名单、native 白名单拒绝；无效命中 token 拒绝；`waitFor` 超时返回 null；`reload_flows` 前仍跑旧脚本、reload 后新任务跑 v2、坏 manifest reload 保留旧版本；仓库 `flow:spike_demo` 用 meta 阈值执行成功；`bun dev/build_flows.ts` 打包成功。未跑单元测试。
- ✅ Flow 热重载迁移 / 类型生成 / 第二游戏包（续，2026-12-18）：
  - **checkpoint 迁移**：`ctx.checkpoint(state)` 经 `quickjs_bridge.c` JSON 序列化（`checkpoint_bytes` 上限校验）并回调 Zig；注册表代际有新版本且流程仍存在时中止旧 VM，`Engine.flowLoop` 取最新快照新建 VM，调用新版本 `resume(ctx, state)` 恢复；无 `resume` 或 resume 报错按失败保留日志；循环迁移上限 16 次；同代 checkpoint 仅校验继续；`dev/build_flows.ts` 打包器同时导出全局 `run`/`resume` 支持 TS 默认导出。QuickJS bridge ABI 升至 2。
  - **类型生成**：`framework/flow/types_gen.zig` + `dev/gen_flow_types.zig` + `zig build flow-types` 从 Zig FlowContext 契约与 `games/fgo/native/module.zig` 的 `task_meta` 生成 `games/fgo/types/fgo.d.ts`（含 `NativeTaskId` 与 `nativeTasks`），不再手改。
  - **第二游戏包**：新增 `games/demo_game/`（`game.json`、独立 `templates/demo/marker.png` + meta、TSX-only `flows/demo_flow`、types）；用 `-templates games/demo_game/templates -flows games/demo_game/flows` 实机验证 `flow:demo_flow` 成功，不改任何 Zig；`game.json` 尚只作元数据，host `-game` 统一加载留 Phase 3。
  - **验证**：`zig build flow-types` 生成 d.ts；`zig build dev-mcp -Doptimize=Debug --prefix <temp>` exit 0；`bun dev/build_flows.ts`（默认与 demo_game 目录）成功。临时 automation-mcp 实测：同代 checkpoint 继续并完成；运行中 v1 sleep 后 checkpoint 时 reload v2，日志显示迁移并 `resume` 收到 `{step:1,n:41}`、v2 完成；新版本缺 resume 时 run failed 报 "flow script must define function resume(ctx, state)"；超大 checkpoint 与循环引用状态报错；demo_game 流程 succeeded。未跑单元测试。
- ✅ 参考 zig-quickjs-ng 完善 FlowRuntime（2026-12-18）：
  - 克隆 `D:\Coding\fgo-refs\zig-quickjs-ng`（MIT，commit `eb1d44c`）只读参考，不引入依赖、不替换 `flow_quickjs.dll` + C bridge。
  - **async / Promise job queue**：`quickjs_bridge.c` 调用 `run`/`resume` 后抽干 `JS_IsJobPending`/`JS_ExecutePendingJob`，支持 `async` flow 中 `await` 续体与 `.then`；返回 Promise rejected 转任务失败并保留错误栈，Promise 永远 pending 报 `flow async entry did not settle`；job 执行期间检查取消与超时。此前 async flow 在首个 await 后静默停止的问题已修复。
  - **reload 语法校验**：flow.js 在 `FlowRegistry.reload` 阶段以 `JS_EVAL_FLAG_COMPILE_ONLY` 编译校验（不执行顶层代码），语法错误在 reload 时失败并保留旧版本；QuickJS bridge ABI 升到 3。
  - **验证**：`zig build dev-mcp -Doptimize=Debug --prefix <temp>` exit 0；临时 automation-mcp 实测 async flow 依次输出 a1/a2/a3 并成功；async 抛出在 await 后转 failed 并带消息+栈；pending Promise 失败；坏语法 reload 返回 `flow.js 语法错误: SyntaxError: expecting ';'`，旧版本流程继续可运行。未跑单元测试。

- ✅ `-game` 游戏包目录解析 + native 参数（2026-12-18）：
  - 新增 `framework/engine/game_pack.zig`：解析 `game.json`（id/displayName/apiVersion/templates/flows/ocr/tables），相对路径按 game 目录解析；`ocr` 省略默认共享 `assets/ocr`；非法/缺失字段 fail-closed。
  - `main.zig`/`mcp_main.zig` 新增 `-game <dir>`；显式 `-templates/-flows/-ocr` 仍可覆盖 game pack；无 `-game` 时保持内置默认路径（旧顶层模板目录、`games/fgo/flows`、`assets/ocr`）。新增 `games/fgo/game.json`（当前指向已有 games/fgo/templates、tables、flows）与 demo_game 的 `-game games/demo_game` 启动路径。
  - `fgo.login` 解析可选 argsJson `{pkg,timeout_ms}`（类型/范围校验，非法 JSON/类型报错 fail-closed）；其余 native 任务保持默认参数。
  - **验证**：`zig build dev-mcp -Doptimize=Debug --prefix <temp>`、`zig build dev-server -Doptimize=Debug --prefix <temp>` exit 0；临时 automation-mcp 仅传 `-game games/demo_game`（不再传 -templates/-flows/-ocr）成功列出 `demo_flow` 并执行 succeeded；stderr 输出 game pack demo_game 路径解析日志。未跑单元测试。

- ✅ 原生循环反向 TSX Hook + 通用命名清理（2026-12-18）：
  - **hook 通道**：`ctx.invokeFlowHook(hook_name, argsJson, outBuf)` → FlowRunner 适配同一 QuickJS VM 的 `globalThis.__flowHooks[name](ctx, state)`，结果 JSON 写回 Zig；结果区分 ok/not_present/failed（原生循环据此不误伤未定义 hook 的流程，hook 失败则 fail-closed）。
  - **战斗挂钩**：`battle.run` 每回合开始前触发 `onTurn`，参数 `{turn,max_turns,strategy,profile}`；返回 `{stop?,strategy?,profile?,max_turns?}` 可中止/切换策略/切换档位/调整上限，未知字段或非法类型拒绝并中止战斗（`aborted=true`）；新增 native 操作 `fgo.battle-once`（从当前战斗界面打一场，解析 `{strategy,max_turns,profile,skip_story}`）。
  - **打包器与类型**：`dev/build_flows.ts` 自动收集 `flow.hooks` 或命名导出 hook（如 `export function onTurn`）；`types_gen.zig` 生成 `TurnHookState/TurnHookDecision/FlowHooks` 与 `FlowModule.hooks`。
  - **安全/鲁棒性**：修复 `JS_ParseJSON` 必须 NUL 结尾导致 hook/resume state 解析越界（C bridge 复制并补 0）；hook 支持 async 并正确取 fulfilled Promise 结果（不再 stringify Promise 成 `{}`）；hook 禁止重入与 checkpoint；hook 抛错/未 settle/超缓冲 fail-closed。
  - **命名去 FGO 化（通用层）**：`framework/flow` 通用桥改为 `FLOW_BRIDGE_EXPORT` / `flow_bridge_*` / `FlowBridgeHost` / `FlowBridgeVm`，DLL 改为 `flow_quickjs.dll`，环境变量 `FLOW_QUICKJS_DLL`；游戏相关仍在 `games/fgo/`。
  - **验证**：`zig build flow-types`、`zig build dev-mcp/dev-server -Doptimize=Debug --prefix <temp>` exit 0；临时 automation-mcp 实测（临时注册 probe native 调用 `invokeFlowHook`，验证后已移除并重建）：async hook 两次返回 `{"turn":N,"strategy":"smart"}` 且流程 succeeded、命名导出 hook succeeded、无 hook 走 not_present、hook 抛错与 hook 内重入 runNative 均 failed 并记录原因；回归 async/reload 语法校验、demo_game `-game`、checkpoint 迁移测试全部通过。未跑单元测试。

- ✅ Phase 3a 资源物理迁移（2026-12-18）：
  - 目录移动：旧顶层模板与表目录迁入 `games/fgo/templates`（16661 文件）与 `games/fgo/tables/`（12 文件）；删除旧的顶层目录。
  - 游戏包自包含：`games/fgo/game.json` 改为相对同包路径 `templates` / `tables` / `flows` / `types`（OCR 仍共享 `assets/ocr`）。
  - 路径统一：`build.zig` 匿名表导入、`games/fgo/host/server_main.zig`/`games/fgo/host/mcp_main.zig` 默认模板目录、`framework/protocol/mcp.zig` 资源路径、`interlude_strategy` 攻略库默认/探测路径（新增 templates 同级 `games/fgo/tables/` 探测并保留迁移前兼容路径）、`ui/src/store.ts` spawn 路径、`dev/` 生成/探针脚本、`.agents` skills、`README.md`/`assets.README.md`/docs 全部更新；`ui` 任务表单标签同步。
  - **验证**：`zig build dev-mcp/dev-server -Doptimize=Debug --prefix <temp>` exit 0；临时 automation-mcp 实测：`-game games/fgo` 可直接加载 `games/fgo/templates`、`list_flows` 含 `spike_demo`、`reload_templates` 16658 文件、`reload_strategies` 139 条、`flow:spike_demo` succeeded；无 `-game` 默认参数同样成功；`-game games/demo_game` 的 `demo_flow` 仍 succeeded。未跑单元测试。
  - 剩余：Phase 3b 通用层领域分组与 FGO 专用源码抽离（进行中），以及发布/打包脚本中的路径校对。

- ✅ Phase 3b-1 通用层领域分组（2026-12-18，后目录改名 framework/）：
  - 新建并迁移：`framework/protocol/`（api/http_server/sse/ui_ws/mcp）、`framework/engine/`（engine.zig/game_pack.zig）、`framework/device/`（device/device_adb/device_mumu/device_mumu_win/device_replay）、`framework/vision/`（vision/templates/ocr/ort/ort_c_api/stb/jpeg/png/opencv_shim）、`framework/notify/`（notify/notify_feishu/feishu_ws）。
  - FGO 任务支撑文件归入任务层：`tables.zig`/`formations.zig`/`battle_tests.zig` → FGO core 目录（最终归入 `games/fgo/core/`）；`framework/root.zig` 继续作为模块聚合根，`games/fgo/host/server_main.zig`/`games/fgo/host/mcp_main.zig`/`framework/env.zig` 保留根入口。
  - 批量重写 49 个 Zig 文件的 `@import` 路径（169 处）及 `build.zig` 测试根路径；更新 docs/README/AGENTS/third_party 中的源码路径引用。
  - **验证**：`zig build dev-mcp/dev-server -Doptimize=Debug --prefix <temp>` exit 0；`zig build flow-types` 通过；临时 automation-mcp 回归（`-game games/fgo`、默认参数、`-game games/demo_game`）：模板/攻略重载、`spike_demo` 与 `demo_flow` 均 succeeded。未跑单元测试。
  - 剩余：Phase 3b-2 用 native 任务注册表解耦 `engine.zig` 对 FGO core 的直接 import，再把 FGO 专用源码迁入 `games/fgo/`（并处理 Zig 模块边界/匿名表导入）。

- ✅ Phase 3b-2a 引擎任务解耦 + FGO 任务 runner 迁入游戏包（2026-12-18）：
  - `context.zig` 从原 core 目录迁至 `framework/engine/context.zig`（通用 Context/CancelToken/TeamProfile/Perf；root 导出 `context`），flow/engine/core 引用同步更新。
  - 新增 `framework/engine/task_registry.zig`：TaskEntry（api.TaskDef + phase + run 回调）、任务列表 JSON、攻略重载回调；Engine 不再 import 任何 FGO core 模块，内置 preview 任务，新增 `startTaskJson(task_id, interval_ms, opts_json)`，任务选项由引擎持有原始 JSON 到任务结束。
  - FGO 专属功能迁出引擎：`games/fgo/native/tasks.zig` 注册所有 FGO 任务 runner、统一解析 opts JSON 为 `FarmOptions`、保留各任务循环与错误日志；`task_defs.zig`（原游戏 core 的 `tasks.zig`）迁入游戏包；`module.zig` 启动注册任务/native 流程操作/策略重载回调。
  - 协议层去除 FarmOptions 解析：`http_server` 直接传请求 body、`mcp`/`ui_ws` 序列化 args JSON 后调用 `startTaskJson`；Engine.reloadStrategies 走游戏注册 loader。
  - **验证**：`zig build dev-mcp/dev-server -Doptimize=Debug --prefix <temp>` exit 0；`zig build flow-types` 通过；临时 automation-mcp 实测 `list_tasks` 含 preview/farm（16084 字节）、`reload_strategies` 139 条、`screenshot` 任务经新 JSON 选项路径 succeeded、`flow:spike_demo` succeeded；临时 automation-server HTTP `/api/tasks/start`(`screenshot`) 返回 ok、正常结束且 `/api/tasks` 含 farm。未跑单元测试。
  - 剩余（3b-2b）：`http_server` 编队 API、MCP FGO 调试工具、`root.zig` core re-export 拆成游戏扩展后，把原 FGO core 目录其余逻辑迁入 `games/fgo/` 独立模块。

- ✅ Phase 3b-2b Core 抽离 + 协议扩展 + 独立游戏模块（2026-12-18）：
  - 新增通用协议扩展：`framework/protocol/http_extension.zig`（Route/RouteContext/Request/ResponseWriter/Extension + 通用 405/二进制响应）与 `framework/protocol/mcp_extension.zig`（ToolDef/ToolContext/Tool/Extension + 共享参数/结果构造）；`http_server.Config.extensions` 与 `mcp.run(..., extensions)` 接收游戏包扩展，`mcp.zig` 仅剩通用工具与协议骨架。
  - FGO 扩展迁入游戏包：`games/fgo/native/http_routes.zig`（编队 GET/POST、从者/礼装目录、目录图像）；`games/fgo/native/mcp_tools.zig`（get_formations/set_formation/strategy_match/mystic_code_probe/master_skill_probe/enemy_target_probe/identify_servant/probe_feature/identify_equip 共 9 个工具）；`framework/protocol/api.zig` 移除 FGO 路由常量。
  - 源码物理迁移：原 FGO core 目录全部 43 个文件 → `games/fgo/core/`，内部对通用模块的引用改为 `@import("neo_fgo")`；`games/fgo/core/root.zig` 导出全部模块；`games/fgo/root.zig` 为 `neo_fgo_game` 模块根，导出 core/native/register/getTaskMeta/http_extension/mcp_extension。
  - 构建与入口：`build.zig` 将模块名 `fgo_native` 改为 `neo_fgo_game`、匿名表导入迁到游戏模块、`battle_tests` 根改到 `games/fgo/core/battle_tests.zig` 并添加 `neo_fgo` 依赖；`games/fgo/host/server_main.zig`/`games/fgo/host/mcp_main.zig` 注册 `neo_fgo_game` 并注入协议扩展；`dev/bench_perf.zig`/`dev/gen_flow_types.zig` 改用 `neo_fgo_game`；`framework/root.zig` 仅导出通用模块；`engine.flow_dir` 去除 FGO 默认值由入口注入。
  - 文档/路径：`AGENTS.md`、`docs/architecture.md`、`docs/flows.md`、`games/fgo/core/README.md`、本文件与相关 UI/dev 注释同步更新。
  - **验证**：`zig build dev-mcp dev-server -Doptimize=Debug --prefix <temp>` exit 0；`zig build flow-types` 生成 d.ts（3 native tasks）；临时 automation-mcp 回归：`list_tasks` 含 farm/preview（16084 字节）、`reload_strategies` 139 条、`screenshot` 与 `flow:spike_demo` succeeded；扩展工具列表 39 项含 9 个 FGO 工具，`get_formations`/`set_formation` 非法槽位/`strategy_match`/`未知工具` 分派正常；临时 automation-server HTTP 回归：`/api/formations` 200、PUT 405、非法 POST 400、`/api/catalog/{servants,equips,image}` 200 与缺失 404、未知路径 404、`/api/tasks` 含 farm。未跑单元测试。

- ✅ 通用 Core 目录改名 framework/（2026-12-18）：`src/` → `framework/`，模块名 `neo_fgo` / `neo_fgo_game` 不变；同步 `build.zig`、docs、源码/UI 注释与第三方说明中的源码路径，清理全部旧 `src/` 路径引用（历史进度条目按当前落点更新）。验证：`zig build --prefix <temp>`、`zig build flow-types` 通过；未跑单元测试。

- ✅ FGO 资源迁入游戏包（2026-12-18）：
  - 运行时资产：`assets/cards/`（476 张立绘卡图，23.2MB）→ `games/fgo/cards/`（与 `templates/` 同级，保持 `servantCardBytes` 的 `{templates_dir}/../cards/{id}.jpg` 相对路径；Phase 3a 模板迁入 `games/fgo/templates` 后卡图未同步迁入导致该端点 404，本次同步）。
  - 抓取产物：`assets/atlas_fallback.tsv`、`assets/portraits-missing.txt`（git mv 保留跟踪）及 gitignore 的 `portraits-src/`（2052 文件，约 1.1GB）、`atlas_cn_manifest.tsv`、`cards-missing.txt` → `games/fgo/assets/`（下载暂存与清单）；顶层 `assets/` 仅保留共享 `ocr/`（PP-OCRv4 ONNX/词典/onnxruntime.dll）。
  - 同步 `.gitignore`、`games/fgo/tools/download_cards.mjs`、`games/fgo/tools/convert_cards.ps1`、`games/fgo/tools/download_faces.mjs`、`games/fgo/tools/game_assets.zig`、`assets.README.md`、`docs/atlas-assets.md`、`games/fgo/templates/SOURCES.md`、`README.md`、`AGENTS.md`、`docs/architecture.md`。
  - **验证**：`zig build --prefix <temp>` 与 `zig build dev-assets --prefix <temp>` 通过；临时 `automation-server` 请求 `/api/catalog/image?kind=servant_card&id=1000100` 返回 200 `image/jpeg` 51969B（与本地文件一致）；未跑单元测试。

- ✅ **能力注册表 + 协议 v2 + 全量 automation 命名（2026-12-18）**：
  - 框架扩展层：新增 `framework/extension/{registry,host}.zig`（CapabilityRegistry / EventRegistry / StatusProvider / Lifecycle / LogObserver / ContextInit / GameHost）与 `framework/{host,app_paths}.zig`；`framework/` 移除全部 FGO 字段/任务/HUD/AP/编队/预载/区域/日志嗅探/流程类型，`statusJson` 输出 `game:{id,state}`，`gameJson` 提供能力/事件目录，`reload` 返回扩展 `game` 对象。
  - 游戏包迁入：新增 `games/fgo/native/runtime.zig`（FGO 状态/HUD 探测/`probe_ap` 能力/`ap` 事件/上下文与生命周期 hooks）、`games/fgo/core/team.zig`；host 入口移至 `games/fgo/host/{server_main,mcp_main}.zig`；`formations.json` 改由 `app_paths` 解析 `%LOCALAPPDATA%\automation\`，旧 `fgo-next` 目录由 `game.json` 的 `legacyDataDirs` 迁移。
  - 协议/UI：`protocol_version=2`；鉴权头 `X-Api-Token`；新增 `GET /api/game`；WS hello `protocol=2/server="automation"` 与通用 `invoke` 命令；UI 改读 `status.game.state`、`/api/game` 事件目录与 `probe_ap` capability，存储键迁移至 `automation_*`（保留旧键读取兼容），nsh 配置/标题/文案去 FGO 化。
  - 命名/工具/文档：exe `automation-server/mcp`、DLL `automation_stb`/`automation_opencv_shim`、`AUTOMATION_*` 环境变量、`automation://skills/` URI、`.agents/skills/automation-*`、dev 脚本与文档同步；`flow-types` 读取 `game.json` 的 `flowTypes` 合并 `games/fgo/types/flow_ext.d.ts` 生成 `games/fgo/types/fgo.d.ts`。
  - **验证**：`zig build flow-types` exit 0（3158 字节，3 native tasks，合并 TurnHook 类型）；`zig build --prefix <temp>` exit 0；`nsh check` exit 0；`zig fmt --check` 对改动 Zig 文件通过；临时 `automation-server`（`-token testtoken`）实测 HTTP 401/version/game/status/reload 与 WS hello/snapshot/invoke `probe_ap` 正常；临时 `automation-mcp -game games/fgo` 实测 initialize/tools(39)/resources(`automation://skills/*`)/status(game state)/list_skills/get_formations 正常；隔离 `LOCALAPPDATA` 实测旧 `fgo-next\formations.json` 迁移到 `automation\` 且 API 可读；未跑单元测试。
- ✅ **TS 战斗策略迁移 + 战斗波次/回合 hook（2026-12-18）**：
  - 策略源迁入 `games/fgo/strategies/`（types/helpers + interlude 34 / advanced 54 / main_story 48 / liberation 2 / rank_up 2 = 140 条，其中 advanced 拆出 5 个 onTurn 特例文件；新增阿摩耳〔卡莲〕特例）；`bun games/fgo/tools/build_strategies.ts` 打包 `dist/manifest.json` + 5 个 `<category>.js`；`node games/fgo/tools/validate_strategies.mjs` 通过（140 条、0 警告）。
  - 新增 `framework/flow/strategy_vm.zig`（复用 flow_quickjs.dll，纯 JSON 调度，stub host 无设备能力）与 `games/fgo/core/strategy_types.zig` / `strategy_runtime.zig`；删除 `interlude_strategy.zig`、`tables/quest_strategies.json`、`dev/validate_quest_strategies.mjs` 及 `build.zig` 对应匿名导入；`config` 选项/重载/查询文案改为策略包路径。
  - 战斗接入：`Battle.init` 应用 `onBattleStart`；`Turn.runTurn` 状态捕获后按波次触发 `onWaveStart`（patch 持久本波次）、每回合触发 `onTurn`（仅当前回合）；状态快照 v1（turn/stage/party np/enemies hp·职阶·名字）；`DirectivePatch` 白名单/范围校验与原子合并；无 hook 不构建状态不调用 JS。`SmartSpec` 增 `no_support`。
  - **验证**：旧 139 条规则经 Node 对拍 0 diff；MCP `strategy_match` 逐条命中 139/139；5 个 advanced onTurn hook 经 QuickJS 实测输出预期 patch；`devbuild -Target mcp/server` 编译通过；未跑单元测试。

- ✅ **Flow 框架扩展 + 强化任务（rankup）TS 全链路实机跑通（2026-12-18）**：
  - OpenCV shim 新增 `ocv_match_all`（阈值内 NMS，ABI 7）并重编 `automation_opencv_shim.dll/.lib`，同步 `build_opencv_shim.ps1`/`work/build_shim.bat` 导出与 README；`Matcher.matchAll`/`Context.matchAll` 返回按 y/x 排序的命中。
  - FlowContext/桥接 ABI 5：`match`/`matchAny`/`waitFor` 支持 ROI；新增 `matchAll`、`ocr(roi)`（manifest `capabilities.ocr` 显式开启）、`imageStats`、`imageFingerprint`、`swipe`、`ctx.options`；Hit 增 `w/h` 且 token 绑定 `frame_gen`（修复 `tapHit` 坐标未归一化）；manifest 支持顶层 `options` 元数据并输出到 `list_flows`；`zig build flow-types` 更新 `games/fgo/types/fgo.d.ts`。
  - Zig 新增 native op `fgo.rankup-battle`（`task_interlude.runBattleOnly`）：复用幕间 Runner 完成 AP/助战/编队/开战 + `fightOnceFull`，胜利抵达结算立即返回，不做结算；`games/fgo/flows/rankup_quest/` 在 TS 中完成启动接管、迦门→强化任务导航、列表扫描、选关、战后结算回列表、循环计次，参数面与 farm/interlude 对齐。
  - 自采模板 `games/fgo/templates/rankup/{page_title,gate_entry,row_anchor,locked_anchor}.png`（全部 MuMu 实机截图，字芯+描边/对比轮廓，登记正负分数）；列表选关按「任务进行度」最右箭头 `imageStats.medianSat` 区分蓝色已打满（~101 跳过）与灰色未打（~43 可选），整卡置灰 / 无「强化关卡」锚点行不参与点击；回顶/到底用 `row_anchor`+`locked_anchor` 纵坐标布局签名（实测 `imageFingerprint` 受卡片闪光动画影响不可用于稳定判定）。
  - **验证**：实机 `flow:rankup_quest` 完整一轮（max_challenges=1）成功：列表回顶→选中喀耳刻2（进度饱和度 43）→助战/编队→Zig 战斗 5 回合胜利→TS 结算确认回到列表→计次 1/1，全程 7m44s；战后喀耳刻2进度打满并从列表消失；另一轮支援页启动接管同样胜利；扫描探针验证从列表底部回顶（31 次滑动 89s，布局签名稳定）与逐页到底（27 页签名变化至底部稳定）；`bun dev/build_flows.ts`、`zig build`、`zig build flow-types`、`pwsh dev/devbuild.ps1 -Target mcp` 通过；按纪律未跑单元测试。

- ✅ **文档与 TODO 整理 + 幕间/强化任务已测试标记（2026-12-19）**：
  - 确认已实机测试通过：`interlude`（自动幕间副本）与 `flow:rankup_quest`（强化任务关卡 TS 流程；2026-12-19 `max_challenges=0` 连刷 12 关 `run_id=2` `succeeded`，结算卡点修复见 `docs/flows.md`）。
  - 新增统一总览 `docs/todo.md`，按「已实机测试通过 / P1 已知问题与优先优化 / P2 待实机验证与校准 / P3 未实现骨架与打包加固」归档；同步更新 `docs/feature-matrix.md`、`docs/flows.md`、`docs/interlude-known-issues.md`、`games/fgo/core/README.md` 与 `AGENTS.md`「阶段状态」。
  - 记录 P1 优化项：`flow:rankup_quest` 的 `ensureTop()` 仍靠多次内容滑动回顶（日志实测已在顶部也耗 3–6s，底部 31 次滑动 89s），待改为识别右侧滚动条滑块并直接拖动回顶（对齐 `task_interlude.zig` / `formation_ui.zig`）。

## 5. 编译与资源纪律

- 依赖预算：除 `third_party/` 的单头文件外零外部依赖；新增任何库先过
  `zig build --timings` 基线对比（`cargo` 类教训：先量再扩）。
  例外：裁剪 OpenCV shim 预编译 DLL（先过性能/体积基准后定版，见
  `third_party/opencv-shim/`），生产识别走它；DLL 缺失时 fail-closed 停机，
  无纯 Zig 匹配回退（纯 Zig 模板匹配实现与基准已移除）。
- 开发内循环：`zig build test` 按模块过滤；`zig build run` 用开发端口 60716 + Replay 设备，
  不碰真机正式实例（60715）。发布：`zig build -Doptimize=ReleaseFast -Dort=true`。
- 资源：帧缓冲复用不逐帧分配；mask bitset；ORT 会话限线程；模板懒加载；
  UI 日志保留最近 300 行；截图 Blob URL 及时 revoke。

## 6. 主要风险

1. **60715 在临时端口段**：启动概率性撞车，已用顺延兜底；手动模式靠 `-addr` 改口。
2. **Zig 0.16 新 Io 接口**：网络/文件 API 刚换代，骨架已按当前 API 落地并编译验证；
   升级 Zig 版本时 http_server 层是主要适配面。
3. **NSH 年轻（0.9.0）**：API 有 churn 风险，隔离在 `ui/src/api.ts`；锁版本不追新。
4. **OCR int8/minimal 未实测**：首发用预编译 dll + fp32（已实测）；int8 模型与 minimal dll 待分发体积有压力时以 `dev/bench_ocr.zig` 复测后引入，注意官方 dll 与 System32 OEM 版的体积差异。
5. **移植回归**：阈值/矩形常量逐字平移 + 金样对拍，移植期禁止顺手改算法。
