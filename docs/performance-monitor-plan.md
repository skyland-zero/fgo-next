# 性能监控面板实施方案

> 状态：前后端均已实施（后端 2026-12-19，前端「性能」页 2026-12-21）。指标与接口实现见下方「11. 实施现状」。
> 关联文档：`docs/performance-optimization.md`（CPU/内存基线）、`docs/ui-design.md`（UI 规范）、`docs/ui-websocket-plan.md`（WS 协议）

## 1. 目标

在桌面 UI 新增一级「性能」页面，任务执行期间每秒采样并绘制类似下图的 2×2 监控卡片：

- **CPU 使用**（% ，单核基准 100%，多线程/多核累计可超过 100）
- **运行内存**（MB，进程工作集）
- **取帧耗时**（ms，每次 `refresh()` 平均耗时）
- **文字识别耗时**（ms，每次 OCR 调用平均耗时）

每张卡显示：当前值（大号等宽数字 + 单位）、最近采样折线（蓝色折线 + 浅灰虚线网格）、全程平均与峰值。

### 已定决策

| 项目 | 决策 |
|---|---|
| 页面位置 | 新增一级页面「性能」，侧栏入口与首页/编队并列；不放 MonitorPane |
| 采样时机 | 仅在任务执行期间采样（1 秒/点）；任务结束停止采样但**保留最后一次结果** |
| 重置时机 | 下次任务启动时重置并重新采样 |
| 指标范围 | 首版仅上述 4 项；数据结构预留扩展（模板匹配、点击等） |
| 依赖 | 不新增第三方依赖，使用现有 NSH `Canvas`、Zig 标准库与 Windows 系统 API |

## 2. 现状与可复用基础

- **耗时计数已有**：`framework/engine/context.zig` 的 `PerfCounters` 已统计 `refresh_count/refresh_ns`、`ocr_count/ocr_ns`，以及 match/batch/tap/cache 等字段。`Context.takePerf()` / `Engine.takePerf()` 目前以 `swap(0)` 清零方式供战斗 `[perf]` 日志与 MCP `perf` 工具使用，**本功能不能复用其清零语义**，否则会抢走战斗日志统计。
- **进程 CPU 取值**：`dev/bench_perf.zig` 已有 Windows `GetProcessTimes` + `GetCurrentProcess` 写法，可取 user+kernel CPU 时间（100ns 单位），搬入运行时即可。
- **进程内存**：Windows `K32GetProcessMemoryInfo`（kernel32 导出，免额外链接 psapi）可取 `WorkingSetSize`；与 `docs/performance-optimization.md` 的口径一致。
- **UI 绘图能力**：NSH `Canvas` 已在 `ui/src/components/HomeOverview.tsx`、`TaskSidebar.tsx` 使用；`draw` 会随读到的 signal 变化和尺寸变化自动重绘，可直接画折线，不需要图表库。
- **页面骨架**：`ui/App.tsx` 按 `activePage` 切换页面；`ui/src/components/TaskSidebar.tsx` 有一级导航按钮（首页/编队）模板；`ui/src/store.ts` 管理 real/mock 状态与 WS 命令。
- **WS 命令通道**：`framework/protocol/ui_ws.zig` 的命令分发（status/tasks/set_preview/set_log/capture/probe_ap）可新增 `perf` 命令；消息走`write_mutex`，输出建议控制在较小体积。

## 3. 指标口径

| 指标 | 定义 | 单位 | 无活动时 |
|---|---|---|---|
| CPU 使用 | 本进程（托管 Engine 的 `automation-server.exe` 或 `automation-mcp.exe`）user+kernel CPU 时间差分 / 采样墙钟间隔 × 100 | %（100 = 单核） | 0 |
| 运行内存 | 当前进程 Working Set（工作集）大小 | MB（1 位小数） | 当前值 |
| 取帧耗时 | 本采样间隔内每次 `Context.refresh()` 平均耗时：`Δ刷新耗时 / Δ刷新尝试次数`；**包含**画面未变化的跳过路径（抓帧与缩放实际已发生） | ms（1 位小数） | `null`（图上断线/不参与统计） |
| 文字识别耗时 | 本采样间隔内每次 OCR 调用的平均耗时：`ΔOCR耗时 / ΔOCR次数`（批量 OCR 按 ROI 调用数计） | ms（1 位小数） | `null`（图上断线/不参与统计） |

统计规则：

- **当前值**：最新一条样本的值。
- **平均**：整次任务运行期间的加权平均：
  - CPU / 内存：按采样点平均；
  - 取帧 / OCR：`全程累计耗时 / 全程累计调用数`（无活动秒不稀释）。
- **峰值**：各采样点中出现的最大单秒平均值（含调用活动的样本）。
- 长任务下曲线只保留最近一段环形缓冲，但平均/峰值由独立累计器覆盖**全程**。

## 4. 后端设计

### 4.1 累计计数（`framework/engine/context.zig`）

保留现有 `PerfCounters` 的 `take()` 清零语义与战斗/MCP 行为不变，新增仅供监控读取的累计原子计数（只增不减，任务启动时随 `engine.perf_counters = .{}` 一起清零）：

- `mon_refresh_count: atomic u32`、`mon_refresh_ns: atomic u64`
  - 在 `Context.refresh()` 的**新帧路径与跳过路径**都记录：`t0` 已在函数入口，返回前累加耗时与次数；不修改原有 `refresh_count/refresh_ns`（后者仅统计换帧）与 `frame_skip_count`。
- `mon_ocr_count: atomic u32`、`mon_ocr_ns: atomic u64`
  - 在 `recordOcr()` 中与现有 `ocr_count/ocr_ns` 同步累加。

通过 `Context` 只读累计值（非破坏性读取），或提供 `PerfCounters.readMonitorTotals()` 供 Engine 采样线程调用。

### 4.2 PerfMonitor（建议新文件 `framework/engine/perf_monitor.zig`）

```text
PerfSample {
  t_ms: i64,          // 采样时刻（服务端毫秒/相对时间）
  elapsed_ms: u64,    // 距任务启动的毫秒数（横轴）
  cpu_pct: f64,
  mem_mb: f64,
  frame_ms: ?f64,     // 本秒无 refresh 调用为 null
  ocr_ms: ?f64,       // 本秒无 OCR 调用为 null
}

PerfStats {
  cpu_avg, cpu_peak: f64,
  mem_avg, mem_peak: f64,
  frame_avg, frame_peak: f64,   // 有调用样本上统计
  ocr_avg, ocr_peak: f64,
}
```

内部状态：

- `run_id: u64`：每次任务启动自增（复用或关联 `task_run_id`），UI 据此判断是否需整体重同步。
- 环形缓冲 `samples: [900]PerfSample`（约 15 分钟，可调），记录最近曲线；另有单调递增游标 `sample_seq` 供增量拉取。
- 全程累计字段用于 `stats`（CPU/内存 sum+max，取帧/OCR 总 ns、总 count 与峰值）。
- 互斥锁保护，采样写入与 WS 读取都很短。

采样线程：

- 任务 `startTaskOpts` 成功后：重置 PerfMonitor（`run_id += 1`、清空样本/统计、记录基线 CPU 时间与 monotonic 起点），创建 1 秒周期采样线程（遵循项目线程栈 1 MB 约定 `stack_size = 1024 * 1024`）。
- 每次采样：
  1. 读取当前进程 user+kernel CPU 时间（`GetProcessTimes`），与上次差值 / 墙钟间隔计算 `cpu_pct`（首次间隔基准在启动时建立，不采无效样本）。
  2. 读取当前进程 Working Set（`K32GetProcessMemoryInfo`）转 MB。
  3. 非破坏性读取 `mon_refresh_*` / `mon_ocr_*` 累计值，与上次采样差值计算 `frame_ms`、`ocr_ms`；`Δcount == 0` 时置 `null`。
  4. 写入环形缓冲并更新全程统计。
- 停止：`finishTask`（含正常结束、失败、`stopTask` 取消）时置停止标志并用条件变量唤醒，join 采样线程；**保留**样本与统计供 UI 查看。join 需避免阻塞任务收尾时间：使用可取消等待/条件变量而非固定睡满 1 秒。
- 任务线程结束流程在 `Engine.finishTask`（任务线程自身）内执行，采样线程是另一线程，可安全 join。若实现上不方便在该处 join，可存线程句柄并在下次任务启动前/Engine deinit 时 join，保证不泄漏线程；启动前先确保上一轮采样线程已退出。
- 取 CPU/内存 API 失败或非 Windows 平台：返回 0/跳过相应值，只降级监控显示，绝不影响任务执行与失败路径。

### 4.3 Windows API 细节

- CPU：`extern "kernel32" fn GetProcessTimes(...)` + `GetCurrentProcess()`；`FILETIME` 转 u64，单位 100ns，累加 kernel+user。`bench_perf.zig` 已用此写法。
- 内存：`extern "kernel32" fn K32GetProcessMemoryInfo(process, counters, cb) c_int`；声明 `PROCESS_MEMORY_COUNTERS`（`cb`, `PageFaultCount`, `PeakWorkingSetSize`, `WorkingSetSize`, ...）。`cb` 填结构体大小；`WorkingSetSize / (1024*1024)` 输出 MB。
- 用 Zig 编译期条件（`builtin.os.tag == .windows`）隔离 Windows 专属代码；非 Windows 返回 null/0，不阻塞编译。

## 5. 前后端契约

遵循 AGENTS 纪律：DTO 只附加不改名改语义；`framework/protocol/api.zig` 与 `ui/src/types.ts` 同步镜像。

### 5.1 DTO

```ts
export interface PerfSample {
  t_ms: number;
  elapsed_ms: number;
  cpu_pct: number;
  mem_mb: number;
  frame_ms: number | null;
  ocr_ms: number | null;
}

export interface PerfStats {
  cpu_avg: number; cpu_peak: number;
  mem_avg: number; mem_peak: number;
  frame_avg: number; frame_peak: number;
  ocr_avg: number; ocr_peak: number;
}

export interface PerfSnapshot {
  running: boolean;      // 任务是否在跑
  sampling: boolean;     // 采样线程是否活跃
  interval_ms: number;   // 1000
  run_id: number;
  sample_count: number;  // 全程已产生样本数（游标）
  resync: boolean;       // true = samples 为完整缓冲，false = 仅增量
  samples: PerfSample[];
  stats: PerfStats;
}
```

Zig 侧在 `framework/protocol/api.zig` 定义镜像 DTO（或在 Engine 中直接序列化，保持字段一致），字段名 snake_case。

### 5.2 WebSocket 命令 `perf`

- 请求：`{ "v":1, "id":N, "cmd":"perf", "args":{ "since": <上次 sample_count>, "limit": <可选> } }`
- 响应（`result.ok=true` 时 `data` 即 `PerfSnapshot`）：
  - 首次连接 / `since` 缺失或 0 / `since > sample_count` / `run_id` 与客户端记录不一致：返回 `resync: true` + 当前环形缓冲全部样本 + stats。
  - 增量：返回 `resync: false` + `since` 之后的样本（最多到当前 `sample_count`）+ 最新 stats。
- 无任务/无样本时返回空 samples、零值 stats（或 `null` 字段按 JSON 数字 0 处理，`frame_ms/ocr_ms` 用 `null`）。
- 可选补 `GET /api/perf?since=N`（REST fallback/调试），与 WS 响应体一致；若首版只做 WS 也可接受，UI 真实模式依赖 WS 主通道。

### 5.3 数据推送节奏

前端仅在「性能」页可见 && `windowVisible` && `backendMode()==="real"` && WS connected 时启动 1 秒定时轮询 `perf` 命令（与现有 preview/log 订阅门控一致）。离开页面、窗口隐藏、断线时停止轮询；重连后以 `since=0` 拉一次完整快照，之后增量。Mock 模式由 store 本地生成模拟样本，定时器同样受页面可见门控。

## 6. 前端设计

### 6.1 新页面 `ui/src/components/PerfPage.tsx`

- 页面容器沿用工作画布内边距，`Scroll` 包裹。
- 顶部标题行：
  - 左：`性能监控`（约 16px 加粗）
  - 右：状态文案，如 `执行期间采样` / `采样中 · 任务运行中` / `任务未运行 · 上次结果`
- 卡片网格：宽屏 2×2，窄窗（如 <560px）单列；卡片样式参照截图：
  - 浅色圆角面板（`rounded-[10px] border border-black/[0.05] bg-white/95 ...`），内边距约 14~16px；
  - 卡片标题（12px，次级文字色）；
  - 大号数值（28~32px，`fontVariant: ["tabular-nums"]`）+ 小号单位；
  - 中部 Canvas 折线（高度约 90~120px）；
  - 底部左右：`平均 xxx` / `峰值 xxx`。
- 空状态：
  - 尚未运行过任务：显示占位说明（等待任务启动）；
  - 任务运行中但样本 <2：显示当前数值，不画线；
  - 无活动秒的 `null` 点在折线上断开（或跳过该点连接前后点，按实现选择；推荐断开避免误导）。

### 6.2 Sparkline 组件（`ui/src/components/ui.tsx` 或独立文件）

- 基于 NSH `Canvas`，props：`values: (number|null)[]`、`color`、`height`（可选 `min/max`）。
- `draw(cx, size)` 内读取 signal（自动重绘）：
  - 画 3 条浅灰虚线水平网格（`setLineDash`），无坐标轴文字；
  - 有效点按 min/max 自适应缩放并留上下 padding（值全相等时居中/给固定范围避免除零）；
  - 折线 `#0067C0`（深色主题用主题 chart/primary 色），线宽约 1.5~2px，`lineJoin/lineCap = "round"`；可选末端小圆点；
  - 处理 points <2、`size.width/height <= 0`、含 null 缺口。
- 大数值格式：CPU `188.7`（1 位小数）+ `%`，内存/耗时 `3869.9` / `65.1`（1 位小数）+ `MB` / `ms`；平均/峰值简单显示 1 位小数。

### 6.3 状态与导航

- `ui/src/types.ts`：追加 `PerfSample/PerfStats/PerfSnapshot` 与 WS 结果类型（如需）。
- `ui/src/store.ts`：
  - `export type NavPage = "home" | "task" | "formation" | "perf"`；
  - 新增 `perfSnapshot`（或 `perfState`）signal，保留 `runId/sampleCount/lastPoll` 等内部变量；
  - `startPerfPolling()/stopPerfPolling()`：1s `setInterval` 调 `runRealCommand("perf", { since }, fallback)`，更新 signal；处理 `resync`；组件卸载/页面离开/隐藏/断线时清理定时器；
  - Mock 模式：本地模拟样本（正弦+噪声+缓慢上升内存）供 UI 测试/无后端展示；
  - `selectPerf()` 或复用 `selectPage("perf")`；首页/任务页切走时保持页面状态可选。
- `ui/src/components/TaskSidebar.tsx`：
  - 在「首页」「编队」旁新增一级入口「性能」，`testID="nav-perf-btn"`、`accessibilityLabel="性能"`；
  - 搜索关键词列表加入「性能/监控/CPU/内存」；
  - `NavGlyph` 扩展 `perf` 图标（14×14 Canvas 矢量，例如仪表/折线/脉冲图标，active 着色）。
- `ui/App.tsx`：
  - 宽屏与窄屏布局均在 `activePage() === "perf"` 时渲染 `<PerfPage />`（与首页/编队同级，左侧栏保持显示；不显示 MonitorPane）；
  - 窄屏没有额外 Tab 时性能页直接占满画布。
- 可能涉及 `ui/src/mockData.ts`（Mock 初值）与 `ui/App.test.tsx` 期望文本/页面切换断言（按需更新，不破坏现有测试）。

## 7. 边界与性能注意

- **不与现有 perf 统计冲突**：只读新增累计值，不改 `takePerf()` 的 swap 清零语义；战斗日志与 MCP `perf` 工具行为保持一致。
- **采样开销**：1 Hz，仅 2 次系统调用 + 原子读取 + 一次锁内 40~60 字节写入；可忽略。采样线程失败/异常不得影响任务线程。
- **线程收尾**：必须在下一任务启动前确保上一采样线程退出，避免重复线程或对已释放对象写入；Engine 析构时清理。
- **长任务**：环形缓冲固定上限，内存恒定；stats 全程累计。
- **画面静止**：refresh 跳过路径也累加监控耗时，避免取帧曲线在等待动画时掉到 0；但无任何 refresh 调用才记 null。
- **非 Windows / API 缺失**：CPU/内存降级 0；不得导致编译/启动失败。
- **任务失败/取消**：`finishTask` 是统一收尾路径（正常/失败/停止），采样线程必须在其中停掉并保留最后数据。
- **跨会话/刷新页面**：WS 重连后 `since=0` 重新拉取当前（或保留的）任务结果；页面刷新不会丢服务端保留数据。

## 8. 涉及文件清单

| 文件 | 改动 |
|---|---|
| `framework/engine/context.zig` | `PerfCounters` 增加 `mon_refresh_*` / `mon_ocr_*` 累计原子计数；`refresh()` 两分支与 `recordOcr()` 累加；只读访问器 |
| `framework/engine/perf_monitor.zig`（新） | `PerfSample`/`PerfStats`、环形缓冲、累计统计、采样线程、Windows CPU/内存读取与降级 |
| `framework/engine/engine.zig` | 持有 `PerfMonitor`；`startTaskOpts` 重置并启动采样；`finishTask` 停止并保留；`perfSnapshotJson(since, alloc)` 序列化；类型 define/映射 |
| `framework/protocol/api.zig` | 追加 Perf DTO（如需与 TS 镜像） |
| `framework/protocol/ui_ws.zig` | 新增 `perf` 命令分发（since/limit 参数、响应 JSON） |
| `framework/protocol/http_server.zig`（可选） | `GET /api/perf`（REST fallback） |
| `ui/src/types.ts` | 镜像 `PerfSample/PerfStats/PerfSnapshot` |
| `ui/src/store.ts` | `NavPage` 加 `perf`；perf signal、轮询/门控/重连重同步、mock 生成 |
| `ui/src/components/PerfPage.tsx`（新） | 监控页面、4 张卡片、空态/状态文案、Sparkline |
| `ui/src/components/ui.tsx` | 可选抽公共 Sparkline 组件 |
| `ui/src/components/TaskSidebar.tsx` | 一级「性能」入口、搜索词、NavGlyph `perf` 图标 |
| `ui/App.tsx` | `activePage === "perf"` 渲染 `PerfPage`（宽/窄布局） |
| `ui/App.test.tsx` | 视需要补页面切换/文本断言 |

## 9. 验证计划

1. **构建**：`pwsh -NoProfile -File dev/devbuild.ps1 -Target server`（或 `mcp`）编译通过；UI `nsh check` 与 `nsh build App.tsx` 通过。
2. **单测纪律**：不主动跑 `zig build test`（项目纪律，仅用户明确要求时执行）；如需局部逻辑自测，可仅在用户指定时跑相关测试目标。
3. **真实后端 + 任务验证**：
   - 启动任务后在「性能」页观察 4 项数值每 1 秒更新，曲线与数值合理；
   - 对照 `logs/automation-mcp.log` 的 `[perf] ... 抓帧/ocr` 与任务管理器核对 CPU/内存量级；
   - 任务结束后确认显示「上次结果」且曲线保留；
   - 重新启动任务确认 `run_id` 变化、数据归零重新采样。
4. **交互/异常**：
   - 离开性能页、隐藏窗口、断线后停止轮询；回到页面恢复并正确 resync；
   - 任务失败/手动停止时采样线程正常退出（无残留线程、无崩溃）；
   - Mock 模式与窄窗（<560px）单列布局显示正常；
   - 无活动秒（长时间等待）取帧/OCR 为 null 时折线不断裂异常、平均/峰值不被稀释。

## 10. 后续可选扩展

- 卡片扩展到模板匹配耗时、点击次数、OCR 缓存命中率、帧跳过率（`PerfCounters` 已有对应计数，只需累计化并加入 DTO/UI）。
- 任务结束后曲线导出/飞书推送摘要。
- 多进程树内存/CPU 统计（若后续拆分出子进程）。


## 11. 实施现状（2026-12-19）

> 本节记录代码实际落地情况。设计与前 10 节一致的部分不重复；差异与新增以本节为准。

### 11.1 已完成（后端）
- **非破坏性双轨计数**：`context.PerfCounters` 用 `PerfCounter`（`live` 供 `take()` 清零 / `total` 只增供监控差分），战斗 `[perf]` 日志与 MCP `perf` 工具行为不变。
- **采样线程**：`framework/engine/perf_monitor.zig`，任务 `begin()` 起 1 Hz 线程（栈 1 MB，条件变量唤醒），`finishTask()` 的 `end()` 停线程并 join；样本与统计保留到下次任务。
- **系统 API**：CPU 用 `GetProcessTimes`（user+kernel），内存用一次 `K32GetProcessMemoryInfo` 取工作集/峰值工作集/提交大小；非 Windows 或失败降级为 0，不影响任务。
- **快照与接口**：`api.PerfSnapshot`（samples + stats + resync/run_id/since 增量），REST `GET /api/perf`、WS `perf` 命令、MCP `perf_monitor` 三通道。
- **指标口径差异**：CPU 为**全核心百分比**（100 = 占满所有核心）并附 `cpu_cores` 等效核数；非本文早期的「单核 100%」。取帧拆为 `capture_ms`（设备抓帧）+`post_ms`（缩放/哈希/后处理），`frame_avg=两者之和`。

### 11.2 本轮新增指标（只附加字段，DTO 不改名）
- **通用周期/阶段分段（协议 v3 已泛化）**：`Context.recordCycle(total_ms, phase_ms, counters)`（仅原子加，无分配/I/O）；`PerfStats.cycle` 给出 `total_avg/total_peak/phase_avg[8]/phase_peak[8]/cycles/counters[4]`，`PerfSample.cycle` 给出本秒 `total_avg/phase_avg[8]`。FGO `turn.zig` 槽位映射：`phase_ms[0..5] = [settle, perceive, skill, card_wait, card_select]`，`counters[0..2] = [card_tries, skills_cast]`。
- **批量并行率**：`batch_parallel_rate`（真正并发派发的批量占比）、`ocr_batch_calls`/`ocr_batch_rois` 绝对值。
- **内存峰值/提交**：`proc_peak_ws_mb`、`commit_mb`（进程级、单调，非任务窗口值）；任务窗口内工作集峰值仍为 `stats.mem_peak`。

### 11.3 历史落盘（本轮新增）
- 新文件 `framework/engine/perf_store.zig`：**每次任务一个** `logs/perf/perf-<run_id>-<时间戳>.jsonl`（每秒一行样本）+ `.meta.json`（任务名、起止、sample_count、全程 stats）。
- **监控不影响任务**：所有文件 I/O 只在采样线程执行（`beginRun`/`appendSample`/`finishRun`）；任务线程只做原子累加，不碰磁盘。全部写失败静默降级。
- **崩溃安全**：按行追加，强杀最多丢最后一行；meta 在采样线程退出前写，出现即代表样本完整。
- **保留**：每次收尾清理超过 `keep_runs=30` 个的最旧 run（按 meta 修改时间）。
- **历史读取**：REST `GET /api/perf/runs`（列表）、`GET /api/perf/history?run_id=&since=&limit=`，MCP `perf_runs`/`perf_history`；只读已完成的 run，不接触当前正在写的文件。
- **关停开关**：`-no-perf-monitor` 或环境变量 `AUTOMATION_PERF_MONITOR=0` → 不建采样线程、不落盘，任务行为与无监控一致。目录可用 `-perf-dir` 覆盖（默认 `<安装目录>/logs/perf`）。

### 11.4 前端「性能」页（2026-12-21 已接入）
- **组件与图表**：新增 `ui/src/components/PerfPage.tsx`，直接采用 `nsh/base/plot`（`Plot` / `Area` / `Line` / `Grid` / `PlotAxis`）绘制 2×2 核心指标曲线（CPU 全核心%、工作集内存、取帧拆分、OCR），折叠区展示扩展诊断指标与通用回合阶段拆解。
- **数据层**：`ui/src/types.ts` 已镜像 `PerfSample/PerfStats/PerfSnapshot/PerfRunSummary/PerfRunList/PerfHistory`；`ui/src/api.ts` 接入 REST `/api/perf`、`/api/perf/runs`、`/api/perf/history`；`ui/src/store.ts` 接入 WS `perf` 命令 1 Hz 增量轮询（REST fallback、页面可见门控）与 Mock 采样/历史种子。
- **入口**：`ui/src/components/TaskSidebar.tsx` 新增一级「性能」入口（`nav-perf-btn`），`ui/App.tsx` 接入路由与 `applyPerfWant` 门控。
- 单测按项目纪律未主动运行；验证以 `nsh check` 与界面实拍对拍为准。
