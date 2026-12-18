# 性能对比与 CPU/内存优化记录（automation vs MaaFgo）

> 日期：2026-12-15
> 环境：AMD Ryzen 5 5600（6 核 12 线程）/ 32 GB / Windows 11 / MuMu 12（`mumu:0`，1280×720 横屏）
> 对象：`automation` ReleaseFast 后端（`automation-server.exe`，Zig 0.17.1）+ 模拟 UI WebSocket 客户端；对照 `MaaFgo` v2.0.52（MXU GUI/WebView2 + MaaFramework + Python agent + adb）

## 1. 结论摘要

- 同场景、同设备、同采样脚本下，**优化前** automation 战斗稳态 CPU 约 0.39~0.41 核，MaaFgo（含 MXU/WebView2 UI）约 0.62~0.63 核；只算 MaaFgo 核心 + Python agent（去掉 WebView2）约 0.32~0.33 核，反而略低于当时的 automation。
- 逐线程采样和 `[perf]` 日志定位出差距来自：
  1. 战斗 `unknown` 分支、进战等待、剧情 `skipDialogue` 等轮询循环把 5~10 次 OCR 当成每 tick 检查执行；ORT rec 默认 6 线程，单次 OCR 消耗的跨线程 CPU 约为墙钟 4 倍。
  2. 引擎/HTTP/WS/通知等所有分配都走 `std.heap.page_allocator`，帧、事件、日志等小分配反复触发 `VirtualAlloc/Free`。
  3. OCR/模板匹配只有单帧缓存：动画期间场景里任意像素变化就清空全部缓存，静态 UI ROI 也被重算。
  4. 任务线程每 180ms 同步编码一次 1280×720 JPEG 预览帧（约 14.4ms/帧）。
- **优化后**（同场景、同 1s 采样）automation：
  - 任务全程 0-106s 平均 CPU **0.505 → 0.189 核**，总 CPU 时间 **53.2 → 19.9s（-63%）**；
  - 战斗稳态 **0.389 → 0.138 核（-65%）**；
  - 启动/加载窗口 **0.78 → 0.285 核**；
  - OCR 单次墙钟约 10.8 → 10.7ms，T1 动画等待 29917 → 29928ms，未发现任务墙钟变慢。
- 现在 automation 战斗稳态 0.138 核已低于 MaaFgo 核心+agent 的约 0.32~0.33 核，约为 MaaFgo 整套进程树的 22%。
- 内存方面 MaaFgo 整树空闲约 663.5MB 工作集 / 452.8MB 私有，任务稳态约 1.24~1.28GB 工作集 / 1.64~1.69GB 私有（约 5~6 分钟后涨到约 1.43GB / 1.83GB）；automation 空闲约 50MB 工作集，任务峰值约 123~127MB。MaaFgo 的 WebView2 空闲单独占约 494.6MB 工作集（约 75%），Python agent 的私有内存在任务期间从约 690MB 持续涨到约 900MB。

## 2. 测量方法与前提

- **采样**：PowerShell 脚本每 1 秒遍历一次目标根进程及其后代进程（MaaFgo 根为 `MaaFgo.exe`；automation 根为 `automation-server.exe`，树中包含 conhost），取 `TotalProcessorTime` 差分计算平均 CPU 核数；`WorkingSet64` / `PrivateMemorySize64` 求和得到进程树工作集/私有内存；`Threads.Count`、`HandleCount` 同理。
  - CPU 核数 = 窗口内进程树 CPU 秒差分 / 墙钟秒；内存为采样点平均/峰值。
  - 同时使用逐线程 CPU 采样（`ProcessThread.TotalProcessorTime`）定位 ORT/OpenCV/任务线程的分布。
- **场景**：同一台 MuMu、同一账号、第三特异点 0 AP 幕间「天之理」（选助战 → 编队 → 开始任务 → 地图流程），不消耗 AP、不使用付费道具；所有运行结束后均退回幕间地图（AP 140/140 未变）。
- **automation**：`zig build -Doptimize=ReleaseFast` 产物，参数 `-templates games/fgo/templates -ocr assets/ocr`；设备 `mumu:0`；任务 `interlude`（`max_challenges=1, skip_story=true, auto_handle_restrictions=true, battle_profile=fast`）；另开一个 Node WebSocket 客户端连接 `/ws/ui?last_seq=0`，只统计 `automation-server.exe` 进程树（**不含测试用 Node WS 客户端**），等价于 UI 预览打开时的服务端开销。
- **MaaFgo**：`D:\Coding\MaaFgo` 现有安装，启动时其自动更新器把 v2.0.50 升到 **v2.0.52**；实例「性能对比-幕间」仅启用任务「自动幕间副本」（挑战次数 1、跳过剧情、自动处理编队限制、首个助战、不吃苹果）；关闭旧实例的自动任务；运行结束后恢复 `config/mxu-MaaFgo.json` 原备份。
  - MaaFgo 使用 `MaaFgo.exe --autostart -i "性能对比-幕间"` 启动任务，GUI 窗口（WebView2）保持打开，属于其正常产品形态。
  - MaaFgo 该场战斗打了 6 分钟以上（wave 2 第 8 回合 HP 仍有约 76 万）仍未结束，为采集数据人工停止并撤退；automation 也在 104s（第 2 回合）停止采样后撤退。**因此这里的结论是资源占用对比，不是完整通关速度对比**。
- 两边同一时间段内的系统负载基本一致；采样脚本自身不计入目标进程树。内存的私有字节在不同构建/运行间会有 Windows ASLR/DLL 映射波动（automation 见第 5 节），工作集更稳定。

## 3. 性能对比结果（优化前 vs MaaFgo）

### 3.1 空闲（已连接设备、未跑任务）

| 指标 | MaaFgo v2.0.52（整树） | automation（优化前，整树） |
|---|---:|---:|
| CPU | 0.005 核 | 0 核 |
| 工作集 | 663.5 MB（峰值 664.8） | 57.7 MB（`automation-server` 50.1） |
| 私有内存 | 452.8 MB（峰值 454.3） | 206.9 MB（`automation-server` 205.8） |
| 线程 | 196（峰值 200） | 23（`automation-server` 21） |
| 句柄 | 4443 | 226 |

MaaFgo 空闲拆分：`MaaFgo.exe` 150.9MB / 116.5MB（工作集/私有）、WebView2 494.6MB / 331.2MB（占整树工作集约 75%）、adb 10.4MB、conhost 7.6MB。

### 3.2 任务战斗稳态

> 窗口：MaaFgo 为进入战斗后的稳定 70s 窗口；automation 优化前为任务启动后 40-100s 窗口（已进入战斗）。同为 1s 采样。

| 指标 | MaaFgo v2.0.52（整树） | automation 优化前 | automation 优化后 |
|---|---:|---:|---:|
| CPU | 0.628 核 | 0.389 核 | **0.138 核** |
| 工作集 | 1278.3 MB（峰值 1320.1） | 122.7 MB（峰值 126.9） | 约 120 MB（峰值约 123） |
| 私有内存 | 1684.6 MB（峰值 1753.8） | 297.5 MB（峰值 301.6） | 见第 5 节（本次构建约 373MB，存在测量波动） |
| 线程 | 241（峰值 242） | 26.1（峰值 29） | 约 21（最终默认 OpenCV 1 线程；峰值约 23） |
| 句柄 | 4985 | 277 | 约 221~278 |

- automation 优化前 30-105s 窗口为 0.406 核，40-100s 窗口为 0.389 核（早期 PLAN 记录约 0.41 核）；优化后 40-100s 窗口阶段 3/4 分别为 0.136 / 0.138 核。
- 任务全程（含启动/进战/战斗，约 106s）：automation 优化前平均 0.505 核、总 CPU 53.2s；优化后平均 0.189 核、总 CPU 19.9s。
- 工作集/私有内存为进程树求和；automation 的 conhost 约 7.6MB 工作集、2 线程已包含在整树数字中。

### 3.3 MaaFgo 任务内部拆分（战斗稳态 70s 窗口）

| 进程 | CPU | 工作集均值/峰值 | 私有内存均值/峰值 | 线程均值 |
|---|---:|---:|---:|---:|
| MaaFgo.exe（MXU 后端 + MaaFramework） | 0.260 核 | 340.5 / 390.2 MB | 549.3 / 606.2 MB | 55.2 |
| WebView2（UI，5 个进程） | 0.303 核 | 529.6 / 531.7 MB | 381.0 / 418.5 MB | 148.3 |
| Python agent | 0.064 核 | 382.3 / 398.8 MB | 747.8 / 764.3 MB | 28.9 |
| adb | 0 核 | 10.4 MB | 4.0 MB | 2.9 |
| conhost | 0 核 | 15.5 MB | 2.5 MB | 5.8 |

- MaaFgo 启动/进战阶段（采样 0-25s）：平均 **1.126 核**，工作集均值 1189.7MB（峰值 1225.2），私有均值 1589.6MB（峰值 1656.2），线程均值 255.3（峰值 262）。
- MaaFgo 稳态 25-200s：平均 **0.618 核**；工作集均值 1235.4MB / 峰值 1287.1MB；私有均值 1635.7MB / 峰值 1714.2MB；线程均值 238.7 / 峰值 251。
- MaaFgo 内存随任务持续上涨：Python agent 私有从约 690MB 涨到约 900MB/工作集从约 320MB 涨到约 534MB，整树约 5~6 分钟后达到约 1.43GB 工作集 / 1.83GB 私有。

### 3.4 对比解读

- **CPU**：整树看 MaaFgo 是优化前 automation 的约 1.6 倍；但把 WebView2（约 0.30 核/529.6MB 工作集）去掉后，MaaFgo 核心 + agent 约 0.32~0.33 核，优化前 automation（约 0.39~0.41 核）略逊。优化后 automation 稳态 0.138 核，已低于 MaaFgo 核心+agent，也约为 MaaFgo 整树的 22%。
- **内存**：MaaFgo 整树约为优化前 automation 的 10 倍工作集 / 5.6 倍私有；即使去掉 WebView2，MaaFgo 核心 + Python agent 仍有约 748MB 工作集 / 1.3GB 私有（约 automation 的 6 倍 / 4.4 倍）。MaaFgo 的 Python agent 在战斗中持续增长到约 900MB 私有，是额外风险点。
- **线程**：MaaFgo 约 196 空闲 / 241 战斗；automation 23 空闲 / 约 21~26 战斗（最终默认 OpenCV 1 线程后约 21 峰值 23）。

## 4. 优化过程记录

### 4.1 定位阶段

1. 先复现任务并读取 `[perf]` debug 日志（`battle.zig`/`turn.zig` 已输出抓帧/OCR/决策分段）：
   - 优化前一次 `T1动画等=29917ms(轮询=330) | 抓帧=233/2659ms ocr=283/3208ms`：30 秒动画等待中轮询 330 次却跑了 **283 次 OCR / 3.2s 墙钟**。
   - `T1资源 抓帧=122/1377ms ocr=46/415ms 等等`。
2. 给 `[perf]` 日志补上 `skip/match/cache/ocr cache` 字段（`battle.zig`）便于后续回归。
3. 写逐线程 CPU 采样脚本，对任务启动 35s 采样：
   - 总 CPU 25.8s；其中 5 个 ORT 线程合计 **16.5 CPU-s（64%）**，任务主线程仅 8.55s；
   - 日志时间线显示 18.4s 时进入「跳过置灰等待对白」→ 17s 多的剧情跳过循环消耗大部分 OCR（每个循环除必要的 `hasSkip` 外，还重复做 `isChooseFriend`、`isBattleResult`、列表/地图、多个弹窗 ROI OCR）。
4. 代码核对发现三个轮询位：
   - `battle.zig` 的 `unknown` 分支：`unknown_ticks >= 8` 后每个 65ms tick 调 `findEnemyStatusClose()`，它先对 700×195 的标题区 OCR，再找关闭按钮；`isBattleResult()` 每 12 tick 一次 OCR。
   - `task_interlude.zig` 进战等待循环：每轮在 `isFadeScreen/isLoading` 之前先跑 `isInSettle`（含 `isBattleResult` OCR）、`isChooseFriend`（模板未命中时再 OCR 右上标题）、`hasSkip`、`hasFormationRestrictionPopup`、`hasRestriction`、多个 `popup_close` OCR 等，加载/过场时一轮 6~8 次 OCR。
   - `skipDialogue`：每轮都走 `isChooseFriend`（含 OCR）和结算检查；每 2 轮 `isInterludeList/isOnMap`（`isOnMap` 内部再做行分类 OCR）；每 3 轮多个弹窗 OCR。
5. 其他定位：
   - 全部生产模块使用 `std.heap.page_allocator`；帧分配 3.68MB/次、事件/日志/HTTP 小分配都走它。
   - 单帧缓存遇到场景动画就失效，静态 UI ROI 每帧重算。
   - 预览 JPEG 每 180ms 同步编码一次（约 14.4ms/帧）。
6. 查了 Zig 上游与生态资料（仅参考，不新增第三方依赖）：
   - Zig `std.heap.SmpAllocator`（PR #22808/文档：面向 ReleaseFast 多线程的通用分配器；`page_allocator` 每次向 OS 要整页）；
   - ONNX Runtime 线程文档及 `onnxruntime-zig` 经验（intra/inter-op 线程数需按负载调，默认物理核数常偏大；零分配 IoBinding 等）；
   - Zig 图像项目 `zigimg`、`kiyo`（纯 Zig JPEG 编解码）、`zignal` 等评估了 JPEG 编码器替换，但考虑编译时间/维护/收益本轮未引入，保留 stb。
   - 对照 Maa 系/ok-script 的“同帧识别缓存/批量 OCR”思路，扩展为按像素指纹跨帧复用的 ROI 备忘录（见下）。

### 4.2 改动明细

> 本轮改动在原本已有的「OCR allow_spinning=0」「默认 match workers=2」「det 懒加载」「无 UI 帧跳过 JPEG」基础上继续。

1. **`framework/engine/context.zig` — 跨帧 ROI 像素指纹备忘录**
   - 新增 `OcrMemoEntry`（48 项）与 `MatchMemoEntry`（128 项环形）：以小 ROI 的像素 FNV-1a 指纹 + 区域 + 模板指针为键，场景其他区域动画变化时仍能复用静态 UI ROI 的 OCR 文本或模板匹配分数/坐标。
   - `ocrText()`、`ocrTextBatch()`、`rawTemplate()` 全部接入；命中计入 `ocr_cache_hit`/`match_cache_hit`。
   - 缩放模板缓存淘汰时同步清空匹配备忘录，避免模板指针地址复用串值；临时模板（`cacheable=false`）不进入备忘录。
   - 支持指纹越界返回 null（不缓存），文本/结果所有权仍由调用方释放。
2. **`games/fgo/core/battle.zig` — 战斗等待轮询降频 + perf 字段**
   - `unknown` 分支的 `findEnemyStatusClose`/`findSkillModalClose` 检查改为在 `unknown_ticks == 8` 及之后每 16 tick（约 1.5s）执行一次，不再每 65ms tick 做 OCR。
   - 新增 `[perf] Tn动画等/资源` 的 `skip/match(cache)/ocr(cache)` 统计字段，便于持续回归。
3. **`games/fgo/core/detect.zig` — `findEnemyStatusClose` 先模板预检**
   - 先找右上角 `cross`/`close`（小 ROI 模板匹配），无叉号直接返回 null，不做标题 OCR；有叉号时才 OCR 确认标题。
4. **`games/fgo/core/task_interlude.zig` — 进战等待 / 剧情跳过降频**
   - 进战等待循环：先查 `isTurnBegin`/`areCommandCardsVisible` 与便宜的 `isFadeScreen`；fade 期间直接 sleep 350ms 跳过所有 OCR 检查；非 fade 时轻量 tick 只查开战按钮，带 OCR 的结算/助战/剧情/弹窗检查每 4 tick（约 1s）执行一次。
   - `skipDialogue`：保留每轮必要 `hasSkip` 与确认按钮识别；`isChooseFriend`/结算/离开界面检查降频（4/12 tick）；列表/地图检查改到 heavy tick。**跳过点击的 300ms/420ms 等节奏不变**。
5. **`framework/vision/ort.zig` — rec 默认 2 线程**
   - 新增 `AUTOMATION_OCR_THREADS` 环境变量覆盖（`0`=ORT 默认，默认值改为 `2`）。
   - 受控启动窗口同场景对比：6 线程 CPU 15.4s、剧情跳过 18.4s、进战 35.8s；2 线程 CPU **10.1s**、剧情跳过 18.6s、进战 35.6s；1 线程 CPU 9.6s 但剧情跳过 20.9s、进战 38.1s（慢约 2.5s，不采用）。
6. **`framework/engine/context.zig` — OpenCV 内部线程默认 1**
   - `AUTOMATION_OCV_THREADS` 默认由 4 改为 1：实测匹配耗时/CPU 基本持平（stage3 与 stage4 对比），但少 OpenCV 线程池约 5 个线程，任务峰值线程从 26~28 降到 21~23。
7. **`games/fgo/host/server_main.zig`、`games/fgo/host/mcp_main.zig`、`framework/protocol/http_server.zig`、`framework/protocol/sse.zig`、`framework/protocol/ui_ws.zig`、`framework/notify/notify_feishu.zig`、`framework/notify/feishu_ws.zig`、`framework/device/device_mumu.zig`**
   - `std.heap.page_allocator` → `std.heap.smp_allocator`，覆盖任务上下文帧/事件/日志/HTTP 连接/WS 推送/通知等全链路分配。
8. **`framework/engine/engine.zig` — 预览帧节流 180→250ms**
   - 预览 JPEG 由约 5.5fps 降到 4fps 上限，匹配前端预览刷新；本次任务采样中 WS 推帧 326→267，换来任务线程阻塞减少与 CPU 降低。无 WS/SSE 消费者时仍完全不编码任务帧。

### 4.3 分阶段实测（automation，同机 ReleaseFast + 模拟 WS）

> 每阶段都跑同一 0 AP 幕间任务；1s 进程树采样。阶段 1~4 所列为本轮连续优化记录，`任务0-30s` 覆盖启动/进战/加载，`战斗40-100s` 为进入战斗后的稳定窗口。由于每场选到的助战/队伍与剧情加载时长略有差异，阶段间启动窗口有少量噪声，CPU 用同一采样器直接测。

| 阶段 | 改动摘要 | 启动 0-30s（核） | 战斗 40-100s（核） | 全程约 106s 平均（核 / 总 CPU 秒） | 任务线程均值/峰值 |
|---|---|---:|---:|---:|---:|
| 基线 | 本轮优化前 | 0.781 | 0.389 | 0.505 / 53.2s | 27.1 / 29 |
| 阶段 1 | smp_allocator + 战斗 unknown 弹窗检查节流 + findEnemyStatusClose 模板预检 + perf 字段 | 0.770 | 0.188 | 0.347 / 36.8s | 25.0 / 27 |
| 阶段 2 | 进战等待循环 fade 优先 + 4 tick 重检查节流（剧情跳过仍每轮 OCR） | 0.731 | 0.189 | 0.368 / 38.7s | 26.7 / 29 |
| 阶段 3 | 跨帧 OCR 备忘录 + skipDialogue 检查降频 + rec 默认 2 线程（本次测量用 OCV_THREADS=1） | 0.313 | 0.136 | 0.194 / 20.6s | 21.1 / 23 |
| 阶段 4 | 跨帧匹配备忘录 + ocrTextBatch 备忘录 + JPEG 250ms（本次测量用 OCV 默认 4） | 0.285 | 0.138 | 0.189 / 19.9s | 26.1 / 28 |

> 最终代码在阶段 4 基础把 OpenCV 线程默认设为 1；阶段 3 已实测 `AUTOMATION_OCV_THREADS=1` 与默认 4 的匹配耗时/CPU 持平且少 5 线程，因此最终线程预期回到约 21 峰值 23。阶段 4 的 26~28 是测量时临时用 OCV=4 的线程数。
> 第 5 节给出 automation 改动后的内存补充说明；本轮目标 CPU，未改变任务帧缓冲大小/模板缓存策略。

### 4.4 任务速度验证与未采纳项

- **速度未被牺牲的证据**
  - OCR 单次平均墙钟：优化前约 10.8ms（69 次/745ms）→ 优化后约 10.7ms（56 次/600ms）；T1 动画等待墙钟 29917ms → 29928ms（一致）。
  - T1 动画等待的 OCR 次数从 283 次/3208ms 降到 56 次/600ms，减少的是敌方演出期间的重复弹窗/结果 OCR 和静态 ROI 重复识别，不改变回合检测的模板轮询节奏（仍每 65ms 检查 `isTurnBegin` 等）。
  - rec 线程 2 的受控启动窗口见 4.2-5：剧情跳过/进战墙钟 18.6/35.6s vs 默认 6 线程 18.4/35.8s。
  - JPEG 节流只影响 UI 预览帧编码频率（4fps 上限），任务逻辑不读取预览帧。
- **未采用/仍可做**
  - `AUTOMATION_OCR_THREADS=1`：CPU 仅再省 ~0.5s/35s 窗口，但剧情跳过慢约 2.5s、进战慢约 2.3s，放弃。
  - `AUTOMATION_OCV_THREADS=1`：匹配耗时不变、线程少 5 个，已设为默认；`AUTOMATION_OCR_THREADS`/`AUTOMATION_OCV_THREADS` 均保留环境变量覆盖。
  - 帧缓冲复用/去掉截图分配拷贝、JPEG 编码器替换（libjpeg-turbo/zig 图像库）本轮未做：需要额外改设备接口或引入/自写编码器，当前收益占比已较小；可作为后续优化项。
  - 未运行 `zig build test`（按项目单元测试纪律）；仅做 `zig build -Doptimize=ReleaseFast` 编译与多次真实 0 AP 幕间任务运行验证。

## 5. 内存与附加观察

- automation 各阶段（`automation-server` 单独统计）：
  - 空闲工作集约 49~50MB；空闲私有内存在不同构建/运行间见 172.5 / 205.6 / 251.8 / 252.9MB（差异远大于代码改动量，疑为 Windows 映射/ASLR/ORT 映射私有页统计波动；工作集稳定）。
  - 任务峰值工作集约 119~128MB；任务私有峰值约 301~376MB（同样存在跨次波动）。
  - 完整进程树空闲约 57.7MB 工作集 / 206.9MB 私有 / 23 线程；任务稳态约 122.7MB 工作集 / 297.5MB 私有 / 26 线程（优化前），优化后工作集约 120MB、线程约 21~23。
- 与 MaaFgo 对比时，即使取 automation 较高的一次私有内存统计（约 376MB 峰值），仍显著低于 MaaFgo 核心 + agent 的约 1.3GB 私有及整树约 1.75GB 私有；工作集差距更明显（约 123MB vs 1278MB）。
- MaaFgo 的 WebView2 空闲占整树工作集约 75%、战斗时约 0.30 核；Python agent 私有持续增长（约 690→900MB）；MXU 进程树空闲约 663.5MB 工作集。

## 6. 复现与参考

- automation 构建：`zig build -Doptimize=ReleaseFast`；启动样例：
  `zig-out\bin\automation-server.exe -addr 127.0.0.1:60750 -templates games/fgo/templates -ocr assets/ocr`
- 连接设备：`POST /api/device/connect {"serial":"mumu:0"}`；WS：`ws://127.0.0.1:<port>/ws/ui?last_seq=0`；
- 启动 0 AP 幕间：`POST /api/tasks/start {"task_id":"interlude","max_challenges":1,"skip_story":true,"auto_handle_restrictions":true,"battle_profile":"fast"}`；调试时按 `[perf]` 日志（需 WS/SSE 接收 log 事件）或 `/api/events` 观察 `抓帧/skip/match(cache)/ocr(cache)`。
- MaaFgo 对比：同目录 `D:\Coding\MaaFgo`，自动幕间副本实例（挑战 1、跳过剧情、自动处理编队限制、首个助战、不吃苹果）；记录前备份并测后恢复 `config/mxu-MaaFgo.json`。
- 参考资料（只读）：
  - Zig `SmpAllocator`：<https://github.com/ziglang/zig/blob/master/lib/std/heap/SmpAllocator.zig>、PR #22808；
  - ONNX Runtime threading：<https://onnxruntime.ai/docs/performance/tune-performance/threading.html>；`onnxruntime-zig`（零分配 IoBinding 思路）；
  - Zig 图像编码项目 `zigimg` / `kiyo` / `zignal`（本轮仅评估，不引入）。
- 相关记录：`PLAN.md` 第 4 节「后端资源占用分析 / CPU 占用优化 / 内存占用优化」条目。

## 7. 代码级性能审查与待优化项（2026-12-15）

> 状态：审查记录 + 2026-12-15 已实施 P0 第 1/2/4 项（见 7.7；其余项仍为待办）。范围覆盖 `context.zig`、`detect.zig`、`ort.zig`、`opencv_shim.zig` + `shim.cpp`、`engine.zig`、`device_mumu.zig`、`templates.zig`、`support.zig`、`turn.zig`、事件分发与 `build.zig`。
> 已有优化（帧内缓存、跨帧 ROI 指纹、有界并发匹配、批 OCR、OpenCV 模板预处理、OCR 自旋关闭、det 懒加载、`smp_allocator`、预览节流）不重复列出，以下为剩余问题。

### 7.1 优先级总览

| 优先级 | 问题 | 位置 | 预期收益 |
|---|---|---|---|
| P0 ✅ | `getEnemyNp` / `countComponents` 每个网格位置单独跨 DLL 调用一次 OpenCV（已改 ABI v4 `ocv_count_components`） | `games/fgo/core/detect.zig:1079-1176`、`framework/vision/opencv_shim.zig:238-266`、`third_party/opencv-shim/shim.cpp:98-110` | 每回合预计省几十~上百 ms |
| P0 ✅ | `roiFingerprint` 对同一 ROI 未命中/写入各算一次整区哈希，且大 ROI 每模板重复扫（已加同帧 ROI 指纹缓存并复用 fp） | `framework/engine/context.zig:762-790,1291-1395,1493-1520` | 消除每帧数十~百 MB 重复内存扫描 |
| P0 ✅ | 预览 JPEG 在任务线程同步编码（实测约 14.4ms/帧；已改异步编码线程 + 订阅门控，见 7.8） | `framework/engine/engine.zig:226-264`、`framework/vision/jpeg.zig:14-43` | 去掉每 250ms 的 14ms 卡顿与 2.7MB 临时分配 |
| P0 ✅ | 截图帧缓冲逐帧 alloc + 整帧 flip 拷贝，旧帧释放（已加 `screenshot_into` + Context 双缓冲交换） | `framework/device/device_mumu.zig:672-713`、`framework/engine/context.zig:629-680` | 消除约 40MB/s 的分配/拷贝/释放 |
| P0 ✅ | `sleepMs` 用 20ms 小步轮询，长等待产生大量唤醒（已改条件变量，见 7.9） | `framework/engine/context.zig:34-45` | 降低空闲唤醒/调度抖动 |
| P0 ✅ | 热路径 `logf("debug", ...)` 无条件分配 + JSON 化 + 事件入环（已分 UI/技术通道 + 文件轮转 + WS 订阅，见 7.10） | `framework/engine/context.zig:1422-1427`、`framework/engine/engine.zig:372-396` 及 `detect.zig`/`turn.zig` 调用点 | 去掉热路径无谓分配与事件广播 |
| P1 | OCR 预处理/解码/批处理细节（`fillQuad` 标量 f64、冗余 memset、逐次小数组分配、argmax 标量） | `framework/vision/ort.zig:341-461,585-670` | OCR 预处理与解码提速 |
| P1 | 编队 6 槽、场上 HP/NP 等 OCR 未成批调用 | `games/fgo/core/detect.zig:560-665`、`games/fgo/core/turn.zig:1525-1563` | 减少多轮 ORT 推理 |
| P1 | 助战姓名逐行归一化分配；礼装 NCC 重复算模板统计；静态表重复解析 | `games/fgo/core/support.zig:468-560,600-647,828-948,1320-1470` | 助战扫描提速 |
| P1 | 未知从者识别串行候选全扫 + 每候选读盘解码切模板 | `games/fgo/core/detect.zig:1235-1327` | 消除身份识别长尾 |
| P1 | 事件环 `orderedRemove(0)` + `eventAfterLocked` 线性扫描 | `framework/engine/engine.zig:352-365,416-450` | 低开销事件分发 |
| P1 | `TemplateStore.load` 命中缓存也加全局锁；`ResizedCache` 线性查 512 项 | `framework/vision/templates.zig:92-150`、`framework/engine/context.zig:458-487,1217-1238` | 减少锁与线性查找 |
| P1 | `zig build` 默认 Debug 构建 | `build.zig:13` | 性能验证/部署避免误用 Debug |
| P2 | 微优化若干 | 见 7.4 | 顺手清理 |

### 7.2 P0 详情与建议

1. **`getEnemyNp` / `countComponents` 逐格调用 OpenCV**
   - `charge*.png` 为 19×14；grid=0 区域 90×21 → 网格 72×8=576 位置，3 模板 × 最多 3 敌 ≈ 5000+ 次 `scoreAt`；grid=2 缩放后约 15×11，区域 80×23 → 66×13=858 位置，最多近 7000 次。
   - 每次 `scoreAt` 跨 DLL → `cv::matchTemplate` → 新建 `cv::Mat result`，开销远大于 19×14 模板本身。
   - 建议给 shim 增加整区结果矩阵接口（例如 `ocv_match_grid` 输出 scores 或在 C++ 内直接二值化并返回连通域计数），一次 `cv::matchTemplate` 即可得到整个网格；至少复用 shim 内 `result` Mat scratch。
2. **`roiFingerprint` 重复整区哈希**
   - `rawTemplate` 查 `match_memo` 前算一次，写入 memo 前再算一次；`ocrText` / `ocrTextBatch` 同样二次计算。
   - 全屏 ROI 3.69MB：单模板 miss 两次哈希读 7.4MB；20 个大 ROI 模板一帧可读 ~150MB。`matchMemoFind/Put` 还是最多 128 项线性扫描；批量匹配路径不查 memo，只在单模板 `bestMatchIndex`/`selectBestEarly`/`firstHit` 外的 `matchInfo`/`matchScore` 路径有效。`getFieldServantIdWithClass` 这类同 ROI 数百模板扫描会反复哈希同一区域。
   - 建议：每帧维护 ROI→fingerprint 小缓存（帧序号 + region 为键），同帧同 region 只算一次；把算好的 fp 传给 `matchMemoPut/ocrMemoPut`；整帧 region 直接用帧序号/帧哈希；大 ROI 可抽样或在帧内只算一次；memo/帧缓存改哈希索引（`AutoHashMap` 或按 region 分组），避免 128 项线性扫和满容量静默丢缓存。批量路径如要复用跨帧 memo，也应先做每帧 region 指纹缓存。
3. **预览 JPEG 同步编码**
   - `Context.refresh()` → `frameAdapter` → `storeTaskFrame` → `encodeJpeg`：任务线程每 250ms 阻塞约 14.4ms；每次分配 2.7MB RGB + `WriteSink` ArrayList 扩容。`frameAdapter` 节流为 `load/store` 非原子 CAS。
   - 建议：专用预览编码线程 + 单槽 latest-wins（旧帧直接丢，不排队）；复用 RGB 缓冲；`WriteSink` 预分配（如 64KB）；可降低预览分辨率（640×360）或换更快 JPEG 编码器；`ui_ws.sendFrame` 先判 `seq == last_frame_seq` 再 `latestFrameCopy`（`framework/protocol/ui_ws.zig:69-82`）。
4. **帧缓冲逐帧分配**
   - MuMu `screenshotFn` 每次 `allocator.alloc(w*h*4)` + `flipRows` 拷贝；`refresh` 替换 `frame_img` 时释放旧帧；非 1280×720 还会 raw+resized 两次分配。90ms 轮询下约 11fps × 3.69MB ≈ 40MB/s 分配/释放；与「帧缓冲复用不逐帧分配」纪律不符。
   - 建议：Context 持有可复用/双缓冲帧（尺寸同且旧帧不再被引用时直接覆写），`resizeRgba` 支持写调用方缓冲，Device 接口支持借用/交换缓冲；MuMu 侧可双输出缓冲避免每次新 `pix`。
5. **`sleepMs` 20ms 分片（已修复）**
   - 300ms 轮询醒 15 次，2600ms 等待醒 130 次，整个任务生命周期常驻约 50 次/秒唤醒。
   - 已改：`CancelToken` 增加 `std.Io.Condition` + mutex，`sleepMs` 用 `waitTimeout` 按绝对截止时间一次等满，`cancel()` 锁内置位后 broadcast 立即唤醒；`reset()` 锁内复位取消位。详见 7.9。
6. **热路径 debug 日志**
   - `Context.logf` 无条件 `allocPrint`；`Engine.publishLog` 无级别过滤，每条日志都 JSON 格式化、加锁入事件环并唤醒订阅者；含 "AP"/"体力" 还触发通知判断。`selectClassScore`、`getFieldServantClassRank`、身份识别、决策 trace 每回合都会打 debug，既耗分配又冲掉 UI 300 条日志缓存。
   - 建议：增加日志级别开关（环境/配置，默认不格式化 debug）；热路径先判级别再格式化，栈缓冲 `bufPrint` 到 `[512]u8` 超长再堆分配；逐候选 debug 改为汇总一条或移除。

### 7.3 P1 详情与建议

- **OCR 预处理/解码**（`framework/vision/ort.zig`）：`fillQuad` 每像素 f64 坐标计算 + 4 次 `sampleAt`（`@floor`/`@intFromFloat`/clamp/浮点转换），建议改 f32/定点增量插值、内部无 clamp 快路径、RGB 三通道向量化；`textBatchLocked` 每次分配 5 个数组 + 每结果 `Writer.Allocating`，小批量可栈数组/复用缓冲；同宽分组下 `@memset(rec_batch_buf,0)` 会被 `fillQuad` 全写满，属多余整块写；`ctcGreedy` 每时间步对 ~6600 类标量 argmax，建议显式 `@Vector` 归约；按宽度完全相等分组会让不同宽调用方退化为单条，需评估调用方统一 ROI 宽度或允许的分组策略（先做文本一致性对拍）。
- **OCR 成批调用**：`readFormationSlots` 6 槽逐个 `ocrText`（6 次技能/宝具行 + 回退 OCR + 助战标签），各槽技能行 ROI 仅 x 偏置不同、宽度相同，可用 `ocrTextBatch` 4+2 两批推理；`ensureServantHp` / captureTurnState 的 3 个我方 HP/NP 也可按 `getEnemyHpAll` 方式合并成一次 `ocrTextBatch`；`getStage/getStageTotal/getAp` 可合并批查询。
- **助战扫描**（`games/fgo/core/support.zig`）：`resolveRowServant` 对每张卡遍历全部 ~400+ `lrows`，每行 `normalizeName` 内部 ArrayList 逐字符 append 多次堆分配；应预计算归一化名缓存或用 `[96]u8` 栈缓冲零分配比较。`scanCardCraftEssence` 22 模板 × 25 粗位置调用 `ceStripeNcc`，每次重算模板均值/方差并两遍 f64 扫描，每卡约 550 次 NCC；建议预计算模板归一化统计、粗筛早停、f32/`@Vector` 或单次 OpenCV `matchTemplate`。`tables.loadServantList/Data/Meta` 每次 `choose()`/`cacheFormation()` 重新解析内嵌 TSV，应做 Engine/任务级缓存。
- **未知从者识别**（`games/fgo/core/detect.zig:1235-1327`）：hint 未命中时对职阶候选逐个 `servantChunks`（首次读盘解码 PNG、`cropImage`、`makeTemplate`）并串行 `matchScoreTemplate`；候选几十个 × 多切片且会触发 ROI 指纹/memo 线性扫描，128 容量帧缓存很快溢出。建议收集候选模板走 `selectBestTemplateEarly`/匹配池批量并早停，加颜色/降采样预筛，`portrait_cache/card_cache` 提升到 Engine 级跨任务复用，尽量利用编队/助战阶段已识别 hint。
- **事件环**（`framework/engine/engine.zig`）：超过 512 条后每次 `orderedRemove(0)` 在锁内 memmove 511 项；`eventAfterLocked` 从头线性扫到 cursor。建议改真正环形缓冲 + head 索引，按单调 event id O(1) 定位。
- **模板/缩放缓存**（`framework/vision/templates.zig`、`framework/engine/context.zig`）：`TemplateStore.load` 命中缓存也全局加锁，任务期间禁 reload，可用不可变快照原子替换实现无锁读或 Context 本地模板指针缓存；`ResizedCache.find` 最多 512 项线性扫描，可改 `(base ptr,w,h)` 哈希表。
- **构建模式**（`build.zig:13`）：`standardOptimizeOption` 默认 Debug；`zig build`/`zig build run` 未带 `-Doptimize=ReleaseFast` 时性能测试/部署会误用 Debug（调试分配器记录栈、安全检查放大开销）。保留文档提示，性能相关任务和基准固定 ReleaseFast。

### 7.4 P2 微优化清单

- `detect.getCardGroup`：`matchEphemeralTemplate` 每次 `ocv_tmpl_create/destroy`，可复用临时模板或改走 shim 整区匹配/连通域接口。
- `ocrMemoPut` 满 48 项后每次插入整体前移数组，改环形索引。
- `ocrTextBatch` 每次分配 `out/done/ArrayList`，小批量可栈上固定缓冲；`areaLocked` 批次循环内 `alloc.alloc(f32,...)` 可复用 `det_buf`/scratch。
- `main.zig:192-203` 每个 HTTP 请求 detach 一个 OS 线程（含频繁 status/screenshot 轮询），请求频率高时可改固定线程池/keep-alive；WS/SSE 每连接 2 线程当前可接受。
- `frameAdapter` 节流改 CAS 或交给编码线程自身节流，避免多消费者并发重复编码。
- `ui/src/store.ts` 每次 `appendLog` `slice` 复制 300 条（日志频率低，影响小）；WS 帧 Blob URL 已及时 revoke，无问题。

### 7.5 Zig 性能实践参考（本轮联网检索）

1. **显式 `@Vector`**：Zig 0.17.0 Release Notes 明确 LLVM 循环自动向量化仍关闭（预计 0.18/LLVM 23 恢复）。热循环用 `std.simd.suggestVectorLength(T) orelse 4`，向量主体 + 标量尾，循环内向量累加、循环外一次 `@reduce`；`u8` 累加先拓宽。适合：`roiFingerprint`、`fillQuad`、`ctcGreedy` argmax、`ceStripeNcc`、`meanBrightness`/像素扫描。
2. **先测再改 + ReleaseFast**：性能验证固定 `-Doptimize=ReleaseFast`；用 `.awake` 单调时钟；基准防优化器消除（`std.mem.doNotOptimizeAway`）；项目已有 `PerfCounters`/MCP `perf`，建议给 `getEnemyNp`、`roiFingerprint`、`fillQuad`、预览编码补分项计数后做真机 A/B。
3. **少分配、复用缓冲**：栈缓冲固定上限、`clearRetainingCapacity()`、`ensureTotalCapacity` 预估容量、每帧/每批 `ArenaAllocator` + `reset(.retain_capacity)`；避免热路径 `allocPrint`、逐行 `normalizeName`、每次 OCR 新建临时数组；表数据解析一次缓存。
4. **阻塞等待用条件变量/事件**：`std.Io.Condition.waitTimeout` / Event + 取消 broadcast，替代小步轮询睡眠。
5. **数据布局**：事件环、缓存表按键/值分数组或改哈希索引，减少线性扫描与缓存行浪费（`std.MultiArrayList` 思路）。

参考链接：
- Zig 0.17.0 Release Notes（loop vectorization disabled）：https://ziglang.org/download/0.17.0/release-notes.html
- Zig Performance（build mode / alloc / timing / layout）：https://zigtutorial.org/performance/
- Zig 0.17 SIMD with `@Vector`：https://pragmaticarun.github.io/zig-zero-to-systems/m15/lesson02.html
- SIMD and Vectors（reduction / chunk 模式）：https://learningzig.org/lessons/23-simd-and-vectors

### 7.6 建议落地顺序

1. `getEnemyNp` 改整区匹配/结果矩阵或 C++ 连通域；
2. `roiFingerprint` 按帧按 ROI 缓存 + memo 改哈希；
3. 预览 JPEG 编码移出任务线程 + 复用缓冲；
4. 帧缓冲复用/双缓冲；
5. `cancel` 等待改 Condition waitTimeout；
6. debug 日志级别过滤 + 栈格式化；
7. 编队/HP/NP OCR 批处理 + 助战姓名归一化预计算/缓存表；
8. 事件环、模板锁/缩放缓存、从者候选批匹配。

### 7.7 已落地记录（2026-12-15，P0 第 1/2/4 项）

1. **P0-1 整区匹配 + 连通域计数**
   - `third_party/opencv-shim/shim.cpp`：ABI v4 新增 `ocv_count_components(handle, tmpl, rx, ry, rw, rh, threshold, outCount)`，一次 `cv::matchTemplate` 得整区结果矩阵后统计 `isfinite(v) && v < threshold` 的 4-连通域数；`ocv_abi_version()` 3→4；`build_opencv_shim.ps1` 导出列表与 `README.md` ABI 清单同步；已重编 `prebuilt/automation_opencv_shim.dll`（5.62MB，导出符号已确认）。
   - `framework/vision/opencv_shim.zig`：`Api.count_components` 可选绑定（v4，旧 DLL 缺符号返回 null），`Matcher.countComponents(tmpl, region, threshold) ?usize` 做边界/模板有效性检查并调用。
   - `games/fgo/core/detect.zig`：`countComponents` 优先调用 `m.countComponents(tmpl, region, 0.1)`，旧 DLL/越界时回退原逐点 `countComponentsSlow`；`getEnemyNp` 调用面不变，阈值/4-连通/NaN 语义与原实现一致。
2. **P0-2 同帧 ROI 指纹缓存 + 复用**
   - `framework/engine/context.zig`：新增 `RoiFpEntry[128]` 同帧缓存 + `frame_gen`/`pix.ptr`/`pix.len` 失效判定；`roiFpCached(img, region)` 同帧同区只算一次指纹，换帧（双缓冲交换）清空。
   - `rawTemplate` 未命中时算一次 fp 同时用于 `matchMemoFind` 与 `matchMemoPut`，不再二次整 ROI 哈希；`ocrText` 用 `roiFpCached` 并在记忆写入时复用同一 fp；`ocrTextBatch` 新增 `miss_fps` 记录每个未命中 ROI 的 fp，批推理结果回写时不再重算指纹。
3. **P0-4 帧缓冲复用 / 双缓冲**
   - `framework/device/device.zig`：`VTable` 增加可选 `screenshot_into(ptr, allocator, dst)` 与 `Device.screenshotInto`（返回 false 时调用方回退拥有式 `screenshot`）；ADB/Replay/测试 FakeDevice 无需改动。
   - `framework/device/device_mumu.zig`：抽出 `captureBufLocked()` 复用内部采集缓冲，新增 `screenshotIntoFn`：复用调用方 `dst.pix`（仅分辨率/尺寸变化时重分配）并执行 `flipRows`；原 `screenshotFn` 保持拥有式语义（connect/preview 等调用不变）。
   - `framework/vision/opencv_shim.zig`：新增 `resizeRgbaInto` 复用输出缓冲（尺寸变化才重分配），`resizeRgba` 委托它保持原接口语义。
   - `framework/engine/context.zig`：新增 `capture_buf` / `fit_buf`；`refresh()` 经 `screenshotInto` 写入 `capture_buf`，非 1280×720 时缩放写入 `fit_buf`；新帧与旧 `frame_img` 双缓冲交换（旧帧缓冲转为下次抓帧/缩放暂存），未变化时保留候选缓冲；`deinit` 释放三份缓冲并避免重复释放。

**验证**：`zig build -Doptimize=ReleaseFast --prefix <临时目录>` 双目标编译通过；重编 DLL 产物已确认含 `ocv_count_components` 导出字符串；按单元测试纪律未运行 `zig build test`；未连接真机/未跑任务（需真机 A/B 验证 `getEnemyNp` 耗时、指纹缓存命中率与刷新分配情况）。

### 7.8 已落地记录（2026-12-15，P0 第 3 项 + 实时画面订阅门控 + 5 秒/帧）

1. **后端订阅门控（默认不推帧）**
   - `framework/protocol/ui_ws.zig`：新增 WS 命令 `set_preview {"enabled":bool,"interval_ms":5000}`（按会话独立、幂等）；`Session.frames_enabled/last_frame_seq` 原子化；`run()` 不再建连即 `addFrameConsumer`，断线自动退订；未订阅会话在 `eventLoop` 跳过 frame 事件且不复制/发送二进制帧；`capture` 单次抓帧不受影响。
   - `framework/engine/engine.zig`：`frame_consumers` 语义改为实时画面观看者数；`addFrameConsumer` 0→1 重置到期时间让首帧尽快出；新增 `preview_interval_ms`（默认 5000ms，可设 500~60000）、`setPreviewIntervalMs/previewIntervalMs`；`Context.refresh` 未换帧时也触发廉价回调，避免 5 秒节流错过静止前的最后一次画面变化。
   - `framework/protocol/sse.zig` + `framework/protocol/http_server.zig`：SSE 默认不登记帧消费者且不转发 frame 事件，需 `/api/events?frames=1` 显式开启；独立 `preview` 任务无观看者时暂停截图/编码。
2. **独立 JPEG 编码线程（latest-wins）**
   - `framework/vision/jpeg.zig`：新增可复用 `Encoder`（复用 2.7MB RGB 转换缓冲、预分配 WriteSink 并复用容量）；`encodeJpeg` 保留为一次性入口。
   - `framework/engine/engine.zig`：新增 `preview_mutex/cond` + 编码线程 + `preview_pending/preview_spare` 双缓冲；任务线程到达预览间隔时只拷入 pending 并唤醒 worker（3.7MB memcpy 一次/5 秒），worker 在锁外编码并写回 `latest_jpeg/frame_seq` 后 `publishFrame`；无观看者/未到期时任务线程零拷贝零编码；`deinit` 调 `shutdownPreview` 唤醒并 join。
3. **前端可见性门控与手动开关**
   - `ui/src/store.ts` + `ui/App.tsx`：新增 `livePreviewEnabled`（默认关）、`livePreviewActive`、`windowVisible`（Page Visibility `visibilitychange`）；生效条件 = 手动开启 && 窗口可见 && 任务页已渲染监控面板（窄窗仅「画面与日志」Tab）&& WS 已连接；200ms 开启防抖、关闭立即退订并 revoke Blob/清空 `frameUrl`；重连后自动重新订阅；手动手动抓帧通过 `manualCapturePending` 放行单帧。
   - `ui/src/components/MonitorPane.tsx`：原「预览任务」快捷按钮替换为「画面 开/关」实时画面开关（`live-preview-toggle-btn`，约 5 秒/帧），保留「抓帧」；占位区显示实时画面状态。旧 `preview` 任务仍可从任务列表启动，启动时自动打开实时画面开关。
   - `ui/src/ws.ts`：新增 `resetFrameSeq()`，重新订阅时保证首帧不被去重丢弃。

**验证**：`zig build -Doptimize=ReleaseFast --prefix <临时目录>` 双目标通过；`nsh check`、`nsh build App.tsx` 通过；按单元测试纪律未运行 `zig build test`；未连接真机实测（需 MuMu + UI 验证：默认隐藏零帧、打开后约 5 秒/帧、最小化/切页自动退订、手动抓帧与断线重连）。

### 7.9 已落地记录（2026-12-15，`sleepMs` 条件变量替换 20ms 轮询）

- `framework/engine/context.zig`：`CancelToken` 新增 `mutex` / `cond`；`cancel(io)` 在锁内置位并 `broadcast` 唤醒；`reset(io)` 锁内复位；`sleepMs` 去掉 20ms 分片循环，按 `.awake` 绝对截止时间调用 `Condition.waitTimeout` 一次等满（超时/虚假唤醒循环按剩余时间续等，取消或 Io 取消返回 true）。
- `framework/engine/engine.zig`：任务启动复位改 `task_token.reset(self.io)`，`stopTask` 取消改 `task_token.cancel(self.io)`。
- 调用方签名同步：`Context.cancel()`、单元测试直接调用 `token.cancel(io)`。

**验证**：ReleaseFast 与 Debug 双目标 `zig build --prefix <临时目录>` 通过；按纪律未运行 `zig build test`。

### 7.10 已落地记录（2026-12-15，P0-6 日志分通道 + 文件轮转 + UI 日志订阅）

1. **UI 通道 / 技术通道分离**
   - `framework/engine/context.zig`：`Deps` 新增 `tech_log_fn/tech_log_ptr`；新增 `Context.techLog/techLogf`；`logf` 优先栈缓冲 `[512]u8` 格式化，超长再堆分配。
   - `framework/engine/engine.zig`：`logAdapter` 将 `debug/trace/perf` 自动路由 `publishTechLog`（仅写日志文件）；`publishLog` 写文件 + 事件环 + UI 日志环 + 通知；`publishTechLog` 只写文件，不 JSON 化/不入环/不通知。审计迁移 77 处技术性 `info/warn/error` 调用到 `techLog/techLogf`（`turn/detect/context/navigate/support/task_*` 等），战斗胜利/选卡/助手扫描/坐标/攻略/性能统计等细节进文件，UI 仅保留进度/成功/失败/可操作警告。
   - 预览编码失败等引擎技术警告改走 `publishTechLog`。
2. **日志文件 sink 与轮转**
   - `framework/engine/engine.zig`：`setLogFile` / `writeLogFile` / `rotateLogLocked`；默认单文件 10MB，按大小轮转保留 `.1`~`.3` 共 3 份；启动时文件超限先轮转；行格式 `<RFC3339> [<level>] <message>`，独立 `log_mutex`，逐行 flush。
   - `games/fgo/host/server_main.zig` 默认 `logs/automation-server.log`（`-log-file` 可覆盖）；`games/fgo/host/mcp_main.zig` 默认 `logs/automation-mcp.log`（`-log-file` 可覆盖）；测试/未设置路径时文件日志关闭。
3. **UI 日志环与订阅协议**
   - `framework/engine/engine.zig`：新增 `UiLogEntry` 环（容量 256，只存 UI 通道日志，带事件 id/time/level/message），`uiLogsJson(limit)` 生成补发 JSON；`appendEventLocked` 返回事件 id。
   - `framework/protocol/ui_ws.zig`：Session 新增 `logs_enabled`（默认开启）；未订阅会话跳过 `log` 事件推送；新增 `set_log {enabled,limit}` 命令，开启时 result.data 返回最新 `limit` 条（默认 200）日志，SSE/事件环只含 UI 日志。
4. **前端可见性门控与补发**
   - `ui/src/store.ts` + `ui/App.tsx` + `ui/src/components/MonitorPane.tsx`：新增 `logSubscriptionEnabled`（默认开）/ `logSubscriptionActive` 和日志工具栏「日志 开/关」按钮；生效条件 = 手动开关 && 窗口可见 && 任务页监控面板已渲染 && WS 已连接；隐藏/切页/关闭立即 `set_log false`（首次连接也会显式同步一次，覆盖服务端默认开启），显示/开启/重连发 `set_log true,limit=200` 拉取并按事件 id 去重合并；本地 UI 操作日志保留；在途/未订阅 log 事件忽略。`LogEntry` 增加可选 `seq`。

**验证**：`zig build -Doptimize=ReleaseFast --prefix <临时目录>`、Debug 构建、`nsh check`、`nsh build App.tsx` 通过；启动临时 server 验证日志文件写入、10MB 预置文件启动轮转（生成 `.1`）、WS `set_log` 默认开启补发 200 条/关闭返回成功；按纪律未运行 `zig build test`；未连接真机/UI 实测。

### 7.11 已落地记录（2026-12-15，识别区域与命中位置日志）

为后续收缩识别 ROI、消除全屏匹配，`Context` 在技术日志文件里记录每次实际 OpenCV 匹配/OCR 调用（缓存命中不重复记，避免刷屏）：

- **模板匹配**（`framework/engine/context.zig` `logMatchEvent`）：
  `[match] op=<m|mt|me|mb|sbe|sbt|fh> fg=<frame_gen> name=<template> r=x,y,w,h ra=<area> full=<0/1> thr=<阈值> sc=<分数> hit=<0/1/2> tl=x,y ts=w,h ctr=cx,cy calc=<本次实际算的模板数> n=<候选总数> ms=<耗时ms>`
  - 单模板真正调用 OpenCV 时记一行（`op=m` 命名匹配/`mt` 模板对象/`me` 临时模板），`tl` 为命中最优左上角，`ctr` 为中心点，`ts` 为模板尺寸；
  - 多模板批量（`mb` bestMatchIndex、`sbe` selectBestEarly、`sbt` selectBestTemplateEarly、`fh` firstHit）每次查询记一行摘要，`calc` 为未命中缓存实际计算的模板数；`hit=2` 表示只取分数的临时模板；
  - 敌方充能连通域计数（`games/fgo/core/detect.zig`）记 `[match] op=cc ... cnt=<连通域数> ms=..`。
- **OCR**（`logOcrEvent`）：
  `[ocr] op=<single|batch> fg=.. r=x,y,w,h ra=.. full=.. src=<ocr|batch> len=.. ms=.. text="<截断到120字节且控制字符清洗>"`
  - 只记实际执行 OCR 的调用；批量 OCR 每个 ROI 一行，`ms` 为该批总耗时。
- `matchResized` 的缩放模板保留基础模板名，日志可对应到源模板名。

分析建议：按 `name`/区域聚类统计 `full=1`、`ra` 过大的调用与 `ra >= 模板面积*N` 的比例；结合 `hit=1` 的 `ctr` 与 ROI 边界距离，把 ROIs 收缩到命中区域加边距；用 `ms` 排序优先处理大区域/高频模板。

**验证**：`zig build -Doptimize=ReleaseFast --prefix <临时目录>` 双目标通过；未运行 `zig build test`；需真机跑一段任务后分析 `logs/automation-server.log`。

> 验证建议：实测前在 `Context`/`battle` 的 `[perf]` 日志补充分项计时（`getEnemyNp`、`roiFingerprint`、OCR 预处理、JPEG 编码、编队 OCR），在 ReleaseFast + MuMu `mumu:0` 上做 0 AP 幕间/战斗对照，保持现有 `PerfSnapshot` 字段只增不改。
## 7. 2026-12-16 战斗提示页探测降频（继续优化）

- 现象：12/16 实机幕间战斗日志单场 122s/4 回合 抓帧=820/3610ms、match=12391/4810ms、ocr=2752/47252ms；其中 battle.zig unknown 分支每拍跑 hasTapHint() 的 5 路 OCR（tap_hint_low/tap_hint/reward_title/power_up_title/power_up_subtitle），4 个 ROI 各约 479 次、合计 43.5s（占 OCR 92%），普通演出帧每拍约 94ms。
- 改动：
  1. context.zig：refresh 时用 16×9 网格采样计算相对上一帧的 frame_motion（0..144 格变化），可区分静止插页与动画帧；逐次 [match]/[ocr] 技术日志默认关闭，AUTOMATION_RECOG_LOG=1 开启。
  2. detect_interlude.zig：hasTapHintBottom 只做模板 + 底部两路 OCR；hasTapHint 保留 3 路标题/副标题 OCR 兜底。
  3. battle.zig：提示探测按帧序号去重；低运动帧 350ms 间隔全量探测，高运动动画帧 fast 800ms / safe 1100ms 只查底部提示，每 3s 一次完整标题 OCR 兜底。
- 实测：绝望性的过去与希望性的未来（113.6s/3 回合）ocr=502/6253ms，提示探测 85 次命中 1 次；随后 109.2s/3 回合 ocr=518/6825ms、87 次命中 0；引导期进程 CPU 约 0.135~0.153 核。zig build -Doptimize=ReleaseFast 通过。

## 8. 2026-12-16 离线基准工具与场上 HP/NP 批 OCR

- 新增 `dev/bench_perf.zig` + `build.zig` 的 `perf-bench` 步骤（产物 `automation-perf-bench.exe`，不进正式发布包）：合成帧假设备驱动真实 `Context`/`Detect`/OpenCV shim/ORT 管线，不依赖真机。运行：`zig build -Doptimize=ReleaseFast perf-bench -- --templates games/fgo/templates --ocr <ocr目录> [--frame <1280x720 RGBA raw>] [--reps n]`。输出 `BENCH <name> median_ms=.. mean_ms=.. min_ms=.. reps=..`（ocr_serial3/batch3 另含 `cpu_per_rep_ms`，经 GetProcessTimes 计 user+kernel）。
- 基线结论（ReleaseFast）：refresh 约 0.19ms、小 ROI 匹配（含整帧转 RGB）约 0.39ms、战斗轮询链约 1.15ms/拍，均非热点；全帧匹配约 112ms（生产轮询不走全帧）。OCR 单条约 12~13ms（宽 ROI 28ms），且 bench_ocr 拆分显示预处理 0.05~0.5ms、CTC 解码 0.16~0.8ms，耗时几乎全在 ORT 推理本身，故 fillQuad/CTC 微优化上限 <3%，本轮未做。
- 优化：`Detect` 新增 `getFieldServantHpList`/`getFieldServantNpList`（只读 positions 里的槽位、一次批 OCR、批失败逐个回退，HP 回退 0 / NP 回退 -1 与单条版一致，解析同走 parseDigits）；`Turn` 的 `captureTurnState`/`ensureServantHp`/`chooseTacticalTarget` 改为批量读取。ROI、解析、回退、同一帧读取语义与单条版逐项对齐，任务流程/点击/等待未动。
- 对比（同一轮、同一图、3 个 HP ROI）：串行墙钟 36.8ms / 总 CPU 65.6ms → 批处理 30.7ms（-17%）/ 53.1ms（-19%）。批处理省的是单次 Run 的线程唤醒/张量创建等固定开销，计算量不变，故墙钟与总 CPU 同降。
- 验证：ReleaseFast 全量构建（双目标 + perf-bench）通过；bench_perf 前后两轮 + CPU 复测一致；未跑 `zig build test`（按单元测试纪律）；未实机跑战斗复测（离线口径，批/串行文本一致）。

