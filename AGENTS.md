# AGENTS.md — fgo-next 工程指南

> 本文件给后续接手的 AI agent 与开发者：先读这里，再读 `PLAN.md`
> （定版方案与阶段进度），最后按任务需要查参考项目。

## 项目概览

- **定位**：FGO 国服自动化。Zig 后端 `fgo-server`（`src/`）+ NSH TSX 前端（`ui/`）。
- **现状**：骨架已完成并验证（2026-12-13），识别与任务逻辑尚未移植。
  进度以 `PLAN.md` 第 4 节「进度记录」为准，每完成一步追加一条（日期 + 证据 + 未做项）。
- **旧工程**在 `D:\Coding\fgo-go`（Go + MyGo），是移植对照组：Phase 7 对拍通过前不删、不改。

## 参考项目（只读，位于仓库外 `D:\Coding\fgo-refs\`）

| 路径 | 上游 | 许可证 | 读它干什么 |
|---|---|---|---|
| `../fgo-refs/FGO-py` | github.com/hgjazhgj/FGO-py | AGPL-3.0 | Phase 3-4 移植源：`fgoDetect` 判定、选卡打分、`ClassicTurn`/`Turn` 策略、`chooseFriend`、选关导航、键位表、Recognizer 阈值；模板坐标系 1280×720 的出处 |
| `../fgo-refs/MaaFgo` | github.com/xlxyvergil/MaaFgo | AGPL-3.0 | 助战筛选 `SupportAction` 的条件与执行顺序、`agent/custom/servant_list.json`、36 项任务功能矩阵；其仓库内的 BBChannel 战斗核心（`bbcdll/`）可看集成方式 |
| `../fgo-refs/MaaFramework` | github.com/MaaXYZ/MaaFramework | LGPL-3.0 | Pipeline 低代码协议与识别接口设计参考。本项目**不链接、不依赖**它，Zig 自实现，仅借鉴协议思想 |
| `../fgo-refs/BBChannel` | github.com/xiaoruanmm/FGOautomation-BBchannel- | 闭源，仅 README | 功能行为参考（操作序列 JSON、多页面、高级选卡条件、搓丸子/友情池/无限池/邮箱整理）。细节见旧工程 `../fgo-go/BBChannel功能调查.md` |

纪律：

1. 参考克隆**只读**：不要在里面改代码、不要把它们提交进本仓库（它们在仓库外）。
2. 删除后按 `README.md`「参考项目」节的 clone 命令重建（`--depth 1` 即可）。
3. **许可证红线**：FGO-py / MaaFgo 为 AGPL-3.0。参考逻辑、常量、数据表没有问题，
   但直接拷贝其代码或资源文件（尤其 MaaFgo 的图像模板资源包）进入 `assets/` 前，
   必须先确认来源并在提交说明里写明——旧工程已按此先例使用过 MaaFgo 模板。
4. BBChannel 为闭源分发软件：只参考公开的功能说明与流程，不做逆向分发包之外的事。

## 目录地图

```
src/main.zig          入口：参数解析、顺延监听（60715→60724）、每连接一线程
src/api.zig           DTO + 路由常量（与 ui/src/types.ts 镜像，改一处改两处）
src/http_server.zig   命令面路由（version/status/devices/tasks 已通，其余 501）
src/sse.zig           事件面（骨架：首帧 status + 5s 心跳；Phase 1 做环形缓冲+补发）
src/engine.zig        状态快照与任务线程占位
src/device*.zig       Device 接口 + ADB/MuMu/Replay
src/vision.zig        RgbaImage/Rect/模板匹配（Phase 2 真实现，@Vector SIMD）
src/templates.zig     模板商店（Phase 2 懒加载 + /api/admin/reload 热重载）
src/ocr.zig ort.zig   OCR 接口 + 空实现；ORT 绑定 Phase 6（-Dort=true）
src/core/             任务层，与旧 internal/core/ 同名逐个移植（对照表见 src/core/README.md）
tables/               生成表 TSV（Phase 3 起生成，细节见 tables/README.md）
third_party/          vendored 单头文件（清单见其 README，Phase 0 落文件）
ui/                   NSH 应用：App.tsx + src/api.ts（fetch + SSE 订阅）+ src/types.ts
dev/smoke.ps1         一条龙冒烟
```

## 构建与验证

```powershell
zig build                                   # 构建 zig-out/bin/fgo-server.exe
zig build test                              # 单测
zig build run -- -addr 127.0.0.1:60715 -templates ../fgo-go/assets/templates -ocr ../fgo-go/assets/ocr
pwsh -File dev/smoke.ps1                    # 开发实例(60716)冒烟：version/status/tasks/SSE
```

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
- 命令面 HTTP REST（路由表见 `PLAN.md` 3.1），错误统一 `{"error":"..."}`，
  鉴权头 `X-Fgo-Token`（后端 `-token` 非空时生效）。
- 事件面 SSE：`GET /api/events`，`id` = 事件序号（环形缓冲 512），
  断线带 `Last-Event-ID` 补发；`frame` 事件带 `seq`，截图走 `GET /api/screenshot`
  拉取并按 seq 去重、~4fps 节流、Blob URL 及时 revoke。
- DTO 只许**附加**新字段/新类型，不许改名改语义；`src/api.zig` 与 `ui/src/types.ts`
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

## 编码与移植纪律

- 移植期阈值/矩形常量**逐字平移**，禁止顺手"优化"；每移植一个文件跑对应旧测试译本。
- 不引入全量 OpenCV / YOLO / MaaFramework 运行时（决策见 `PLAN.md` 第 1 节）；
  例外是裁剪 OpenCV shim（`third_party/opencv-shim/`，core+imgproc 静态单 DLL、动态加载可选）。
- 帧缓冲复用不逐帧分配；模板懒加载；mask 目标格式为 bitset；ORT 会话限线程数。
- 新依赖入场规则：优先 vendored 单头文件 C 库，新增前先量编译时间基线。

## 阶段状态（以 PLAN.md 进度记录为准）

- ✅ Phase 1 骨架（2026-12-13）
- ✅ D1 ADB 设备通道（2026-12-13）：枚举/RawWithGzip 截图/AdbShell 输入/connect 真路由/截图端点，实机验证通过。方案与里程碑见 `docs/device-connection.md`。
- ✅ D2 MuMu 高速通道（2026-12-13）：nemu FFI（自声明 kernel32 加载，std.DynLib 在 Windows 不可用）+ 键码映射 + 版本门槛，实机验证通过。
- ✅ Phase 2 preview 闭环（2026-12-13）：任务启停接真 + 捕获线程 + SSE 事件枢纽（补发/心跳）+ 模板 reload 计数，实机验证通过。
- ✅ 功能骨架（2026-12-13）：任务注册表 22 条 + core 占位模块 + 引擎注册表分发，对照见 `docs/feature-matrix.md`。
- ✅ 模板匹配基线（2026-12-13）：纯 Zig SQDIFF_NORMED/mask 已落地并移植 Go 单测（剪枝已改严格下界）；
  可选裁剪 OpenCV shim 已集成（`-Dopencv=true`，见 `third_party/opencv-shim/README.md`）。SIMD 优化版待基准后择机并入 → Phase 3 核心移植。
- ✅ OCR 集成（2026-12-13，Phase 6 提前）：`src/ort.zig` 动态加载 onnxruntime.dll 1.17.x + PP-OCRv4 fp32 det/rec 全管线（rec 默认线程/det 4 线程，基准见 `dev/bench_ocr.zig`）；engine `initOcr` 接线 `-ocr`，缺失降级 NullOcr。Context 的 OCRInt/OCRText 随 Phase 3 core 移植接入。
- ⏳ D3 真机加固：连接指南已入 README；unauthorized/offline 实机验证需真手机配合（当前仅 MuMu 在连）。
- ⏭ 下一步：Phase 3 核心移植（card→detect→turn/smart/battle→farm，Context 接入 engine.ocr()）；其余 Phase 0 探针（NSH 截图 Blob 刷新与 spawn 路径授权）待打包阶段处理。
