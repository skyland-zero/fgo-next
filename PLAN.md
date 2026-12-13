# fgo-next 实施方案（定版）

## 1. 定版决策

| 项 | 决定 | 理由 |
|---|---|---|
| 后端语言 | Zig（单可执行文件 `fgo-server`） | 编译快（惰性编译、零依赖）；性能 C 级；无 GC、资源低 |
| 前端 | NSH TSX（`ui/`，nsh CLI 0.9.0） | 原生渲染，TSX 热更新零编译；不用 Electron |
| 通信 | HTTP 命令面 + SSE 事件面 + HTTP 截图拉取 | 契约复用旧工程已验证的 DTO/路由；SSE 补发语义与长轮询游标一致但连接更干净 |
| 默认端口 | 60715（开发 60716） | 含生日 0715。60715 在 Windows 临时端口段内，启动做 60715→60724 顺延兜底 |
| 识别路线 | 纯 Zig 模板匹配为基线（`src/vision.zig` SQDIFF_NORMED+mask，与 Go 金样对拍）；可选裁剪 OpenCV shim 加速（`-Dopencv=true`，静态单 DLL 5.4 MB，动态加载、缺失自动回退）；不用 YOLO 与全量 OpenCV | 2026-12-13 基准：纯标量慢 1.5–240 倍，SIMD+积分图+多线程可追平 ROI 但全屏大模板仍差 FFT 约 6.7 倍；裁剪 shim 与官方全量同性能、体积 −93%（完整记录见 `docs/opencv-trim-integration.md`，操作手册见 `third_party/opencv-shim/README.md`） |
| OCR | PP-OCRv4 经 ORT 的 C API（`@cImport` + 动态加载 dll），模型沿用 `assets/ocr/` | 与 Rust 方案用同一份 ORT dll，推理性能同级；det 后处理自写，rec-only 先行 |
| 设备通道 | ADB（screencap\|gzip + input）与 MuMu（nemu DLL FFI）双通道 | 协议与旧版完全一致，移植可对拍 |
| 生成表 | TSV 数据文件 + `@embedFile`，启动解析 | 避开几千行常量数组的编译开销 |

## 2. 目录（骨架现状）

```
build.zig / build.zig.zon   构建：模块、-Dort 开关、test 步
src/main.zig                入口：参数/顺延监听/每连接一线程
src/api.zig                 DTO + 路由常量（与 ui/src/types.ts 镜像）
src/http_server.zig         命令面路由（骨架：真实响应 version/status/devices/tasks）
src/sse.zig                 事件面（骨架：首帧 status + 心跳；Phase 1 做环形缓冲+补发）
src/engine.zig              状态机 + 帧缓存（骨架：仅状态字段）
src/device*.zig             Device 接口 + ADB/MuMu/Replay 实现（骨架桩）
src/vision.zig              RgbaImage/Rect/Template + 匹配占位（Phase 2 真实现）
src/templates.zig           模板商店占位（Phase 2 懒加载+热重载）
src/ocr.zig src/ort.zig     OCR 接口+空实现；ORT 绑定 Phase 6
src/core/                   任务层（与旧 internal/core/ 同名逐个移植，Phase 3-4）
tables/                     生成表 TSV（Phase 3 起生成）
third_party/                vendored 的 stb/miniz/ORT 头文件（见其 README）
ui/                         NSH 应用（nsh init --template ts 生成后改造）
dev/smoke.ps1               一条龙冒烟
```

## 3. 通信协议

### 3.1 命令面（HTTP REST，冻结契约）

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/status` | 状态快照（兼启动探针） |
| GET | `/api/version` | `{"impl":"zig","protocol":1,"version":"0.1.0"}` 握手 |
| GET | `/api/devices` | 设备列表 |
| POST | `/api/device/connect` | `{"serial":""}` |
| GET | `/api/tasks` | 任务定义（UI 动态表单数据源） |
| POST | `/api/tasks/start` | `{"task_id":"farm","opts":{...}}` |
| POST | `/api/tasks/stop` | |
| GET | `/api/screenshot` | 最新帧 JPEG，响应头 `X-Frame-Seq` |
| POST | `/api/admin/reload` | `{"templates":true}`，清模板缓存（token 必填场景除外） |

DTO 字段名照旧工程 `service.go`（snake_case）；错误统一 `{"error":"..."}`；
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
2. 不通且开关开 → `process.spawn` 拉起同目录 `fgo-server.exe`，传 `-addr/-templates/-ocr` 绝对路径；绑定被占时后端顺延端口并在 stdout 打印 `[info] fgo-server listening host:port`，UI 解析对齐；
3. spawn 模式 UI 退出连带杀后端。`process.execute` 精确路径授权问题在 Phase 0 验证，退路：不声明 capabilities 或手动启动模式。

## 4. 阶段与验收闸

| 阶段 | 内容 | 闸口 |
|---|---|---|
| 0 探针 | NSH：fetch/SSE 流消费/截图 Blob→Image/spawn/中文输入；Zig：MuMu 取帧、ADB 解码帧、ORT `@cImport` 跑通 rec 推理、Zig 0.16 http 流式响应确认 | 任一不过先换退路（长轮询回退、手动启动后端、ORT 手写函数表），不带病进全量。**状态：未动（骨架先行，探针项见下方进度记录）** |
| 1 骨架（✅ 已完成 2026-12-13） | DTO+路由桩、SSE 首帧、NSH parity 界面占位 | `zig build test` 全绿；smoke 脚本三碰通（实测结果见进度记录） |
| 2 识别链路 | 模板匹配/Fit 对齐 Go 金样、ADB 通道、preview 任务、模板热重载、Replay 喂帧 | 真实截图全模板扫描分数与 Go 版一致 |
| 3 核心移植 | card（60 排列）→ detect 全套（常量逐字平移）→ turn/smart/battle → farm；生成表切 TSV | 移植现有单测全绿（合成画面整场战斗、真实截图判定） |
| 4 日常任务 | mail/daily/navigate/support/material | 对应 Go 测试移植全绿 |
| 5 MuMu 通道 | FFI 9 函数 + 进程路径定位（`mumu_win.go` 平移） | 真机 MuMu 截图+点击 |
| 6 OCR | rec-only（ORT）→ det 全帧后处理 | 与 Go 版 ingot 结果一致率、耗时对比达标 |
| 7 切换打包 | 组装 `dist/`（NSH app + fgo-server.exe + onnxruntime.dll + assets） | 双通道真机 farm 全程验收后才删旧 Go 工程代码（git tag 留回滚点） |

### 进度记录

- **2026-12-13 骨架落地**（工程 `D:\Coding\fgo-next`，已 `git init`，未提交）：
  - 环境确认：Zig 0.16.0、NSH 0.9.0（本机均已安装）。
  - 后端：`zig build` 通过，产物 `zig-out/bin/fgo-server.exe`（约 2.07 MB）；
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
  Win32Finder 的 MuMu 版本探测）与旧工程已实测的双通道实现，
  写定 `docs/device-connection.md`（MuMu 高速通道 + ADB 真机/模拟器通道，
  D1 ADB → D2 MuMu → D3 真机加固）。其中纠正一处旧版隐患：MuMu 按键必须做
  Android→Linux 键码映射，旧 Go 版直传 Android 码在 MuMu 上是错的。
- **2026-12-13 D1 ADB 设备通道落地**（详见 `docs/device-connection.md`）：
  - `src/device_adb.zig` 全实现：`adb devices` 枚举/解析（unauthorized/offline 状态透传）、
    RawWithGzip 截图（`screencap | gzip -1` + 标准库 flate 解压 + 「总长−4wh」定位像素）、
    AdbShell 输入（tap/swipe/key/text，空格→`%s`）、启停 App（monkey/force-stop，
    代码就绪未实机点验）；坐标基准只认截图实际尺寸（warmup 帧锁定，wm size 仅兜底）。
  - 探针结论：Zig 0.16 `std.process.run`（带 Io.Timeout 超时）与
    `std.compress.flate` gzip 解码均直接可用，miniz 无需 vendored。
  - `src/jpeg.zig`：vendored stb_image_write v1.19（无 jpg_to_mem，用 jpg_to_func 回调收集）。
  - `src/engine.zig` 设备状态机 + `http_server` 真路由：`/api/devices`、`/api/device/connect`
    （空 serial 自动选首个就绪设备，warmup 截图成功才算连上，错误翻译 unauthorized/offline）、
    `/api/screenshot`（无任务时现抓一帧刷新缓存，JPEG + `X-Frame-Seq` 头）。
  - 验证证据：`zig build`/`zig build test` 全绿（22 例，含新解析/解码/转义单测）；
    环境门控真机测试 `FGO_ADB_TEST=auto zig build test` 通过（对 MuMu ADB 口
    截图+tap+swipe+key+text）；`dev/smoke.ps1` 扩展后全绿（devices 见三台 MuMu ADB 口、
    connect 成功、status connected、screenshot 回 1280×720 JPEG 且带 seq 头）；
    前端 `nsh check/test/build` 通过（设备列表点选连接 + Image 预览已接线，
    视觉效果待人工 `nsh run ui` 确认）。
- **2026-12-13 功能骨架定版（MaaFgo/BBChannel 调研）**：对照 MaaFgo 35 个任务、
  BBChannel 功能清单（旧工程 BBChannel功能调查.md）与旧 Go 九任务，建任务注册表
  （`src/core/tasks.zig`，22 条带分组，旧 Go 九任务定义逐字平移、新条目暂定选项）、
  core 占位模块 12 个文件（task_farm/mail/login/daily/lottery/scan/enhance/story/misc +
  navigate/support/plan）、引擎分发泛化（preview 真循环、其余桩启动告警后收尾）、
  `/api/tasks` 改注册表全量输出（TaskDef 新增附加字段 group）。对照全表见
  `docs/feature-matrix.md`（含 BBC 非集成项与命名冲突 lottery/infinity-pool 的区分）。
  验证：单测全绿（含注册表唯一性与 JSON 真解析）、实机 tasks=22 四组齐、farm 桩启动
  SSE 告警可见、未知任务报错；期间抓到两处手写 JSON 引号 bug 并补真解析回归测试。
- **2026-12-13 Phase 2 preview 闭环落地**：
  - 引擎任务线程：`/api/tasks/start` 接真（仅 preview，未连设备自动连接，interval 默认 300ms 与旧 Go 版对齐）、
    捕获循环以间隔截图→JPEG→刷帧缓存→发 SSE frame 事件；`/api/tasks/stop` 同步停机并等线程退出；
    运行中 `/api/screenshot` 改发缓存帧。未知任务/重复启动明确报错。
  - SSE 正式化：引擎事件枢纽（环形缓冲 512、序号递增、log/status/frame 三类事件），
    断线带 `Last-Event-ID` 补发、超窗从最早保留事件续传，空闲 5s 心跳。
  - 模板商店第一刀：`TemplateStore` 缓存结构 + reload 重数目录（实测旧工程模板目录 3813 个文件）并清空缓存，
    `/api/admin/reload` 返回 `{ok, templates, count}`；按名懒加载解码随模板匹配切片落地。
  - 验证证据：单测全绿（事件序号/补发游标/环淘汰、运行中发缓存帧、未知与重复启动被拒、reload 清缓存与计数）；
    `dev/smoke.ps1` 扩展后全绿（start→运行中→SSE frame 事件→stop→已停止 全链路）；
    SSE 手工实测断线补发（Last-Event-ID: 11 重连后直接续 id 12，无合成首帧）；
    前端补 开始预览/停止/重载模板 按钮，`nsh check/test/build` 全绿。
- **2026-12-13 D2 MuMu 高速通道落地**（详见 `docs/device-connection.md` 第 4 节）：
  - `src/device_mumu.zig`：Paths 定位（`FGO_MUMU_PATH`→进程→常见路径，nx_main/shell 双布局）、
    MuMuManager info/version 子进程与 JSON 解析、版本门槛（< 6.3.2.0 时列表标注且 connect 拒绝并指引 ADB）、
    nemu 9 函数加载（自声明 kernel32 LoadLibraryExW/GetProcAddress——0.16 的 std.DynLib 在 Windows 是 compileError）、
    句柄注册表+引用计数、截图回绕翻转与分辨率变化内部重试、触摸（pointer 从 1 起、16ms move 插值、整段手势持锁）、
    按键 Android→Linux 完整映射表（转写自 Maa MuMuPlayerExtras，纠正旧 Go 版直传错误）、文本字节计长。
  - `src/device_mumu_win.zig`：Toolhelp 进程快照定位 MuMuNxDevice.exe 反推根目录（0.16 无此绑定，自声明 extern）。
  - 引擎：`/api/devices` 合并（MuMu 运行中条目在前，同台双入口）、connect 空 serial 优先 MuMu、空错误可读。
  - 验证证据：单测全绿（实例 JSON/版本门槛边界/键码关键项/序列号/行翻转）；
    门控真机测试 `FGO_MUMU_TEST=auto` 直跑 test.exe 31/31（实例 0 帧 1280×720、连拍 20 帧 capture 平均约 5ms、tap/swipe/key/text 通）——注：经 `zig build test` 跑时 DLL 的 printf 会污染 runner 的 stdout 协议行（测试本身通过，直跑 exe 为准）；
    HTTP 实测：devices 见 mumu:0 在首位、connect/screenshot 通、ADB↔MuMu 来回切换干净、mumu:9999 报可读错误；
    **翻转正确性实证**：同屏 MuMu 帧 vs ADB 帧采样平均像素差 4.12（翻转版 249.59）。
- **2026-12-13 模板匹配基线 + 裁剪 OpenCV shim 集成**：
  - `src/vision.zig` 落地纯 Zig SQDIFF_NORMED+mask（整数累加、严格下界剪枝），
    移植旧 Go `match_test.go` 四用例 + 区域/中心点/剪枝一致性测试；基准对照中发现
    Go 版逐像素剪枝条件并非下界、会在“模板不存在”时误剪真实最优点（纯 Zig 复现
    0.161031 vs 真值 0.158483），已改严格下界并加全算对照 `matchTemplateBruteForce`。
  - 性能基准（`dev/bench_match.zig`，真实模板贴入 1280×720 帧）：纯标量全屏慢
    8–240 倍、ROI 慢 1.5–62 倍；SIMD 位置并行+积分图+按行多线程原型可追平 ROI
    （≤5 ms）、全屏大模板仍差 OpenCV 的 FFT 约 6.7 倍（原型未合入主线）。
  - 裁剪构建：OpenCV 5.1.0 只编 core+imgproc（关 IPP/OpenCL/FFMPEG，AVX2 派发），
    静态链接进单个 `fgo_opencv_shim.dll`（5.42 MB，链接器死代码剥离；官方全量
    79.5 MB、裁剪共享库 19.7 MB），性能与官方全量基本一致；脚本与踩坑见
    `third_party/opencv-shim/README.md`。期间定位 `cv::minMaxLoc` 含 NaN 时漏最小值
    的问题，shim 内改手写扫描跳过 NaN/Inf。
  - 集成形态：`src/opencv_shim.zig` 经 LoadLibraryExW 动态加载（kernel32 自声明，
    同 MuMu 模式），`zig build -Dopencv=true` 把 DLL 装进 `zig-out/bin`；
    默认构建不带 DLL 时自动回退纯 Zig 实现，exe 仍可运行。
  - 验证证据：`zig build test` 全绿（62/62，含 shim 匹配植入模板用例）；
    `zig build -Dopencv=true` 后 `zig-out/bin/` 有 exe + shim DLL，实机启动
    `/api/version`、`/api/status` 正常。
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
  落地：`src/ort.zig` 真实现（LoadLibraryExW→OrtGetApiBase→GetApi(17)，`@cImport`
  vendored v1.17.1 头文件只取类型，dll 搜索顺序 FGO_ORT_DLL→系统→ocr 目录）、
  `src/ocr.zig` 接口补 allocator 参数与所有权语义、engine 经 `initOcr(ocr_dir)`
  接线（失败 warn 降级 NullOcr），main 的 `-ocr` 参数自此真生效。预处理/CTC/DB
  后处理逐项对齐 ingot 语义（48 高、>1.5× 最近邻、ImageNet 归一、0.3/0.6/1.5 阈值）。
  验证：`zig build test` 全绿（CTC/数字/裁剪宽单测 + FGO_OCR_TEST 门控管线实测）、
  ReleaseFast 构建、服务器实启日志「OCR 已加载 (onnxruntime 1.17.1)」、`dev/smoke.ps1` 全绿。
  未做：minimal-build dll 与 int8 模型未实测（本机 Python 不可用、无现成量化模型），
  分发体积有硬限制时再以同一基准复测后引入；官方 1.17.2 dll 大小/速度打包时复核。

## 5. 编译与资源纪律

- 依赖预算：除 `third_party/` 的单头文件外零外部依赖；新增任何库先过
  `zig build --timings` 基线对比（`cargo` 类教训：先量再扩）。
  例外：裁剪 OpenCV shim 预编译 DLL（先过性能/体积基准后定版，见
  `third_party/opencv-shim/`），且为可选动态加载、缺失不影响纯 Zig 路径。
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
