# UI WebSocket 主通道实施方案

> 状态：已实现（2026-12-15 后端 + NSH UI 主通道接入；验证见第 8 节）。目标：NSH UI 通过 WebSocket 控制后端并接收实时状态/日志/画面；HTTP REST 与 SSE 保留为调试、脚本、MCP/兼容入口；复用 `60715` 的 HTTP Upgrade。

## 1. 背景与结论

当前 UI 主工作台仍以 Mock 驱动，只有通知设置页走 HTTP；后端已有 REST 命令面、SSE 事件面与截图端点。为满足“UI 控制后端 + 尽量实时”：

- UI 主通道使用 `GET /ws/ui` WebSocket；
- 复用 `127.0.0.1:60715`，通过 `Upgrade: websocket` 升级，不新增端口；
- REST（`/api/*`）和 SSE（`/api/events`）不删除，保留为 fallback、调试、脚本和兼容入口；
- MCP 是 stdio 通道，不受影响；
- Zig 0.17.1 的 `std.http.Server.Request.upgradeRequested()` / `respondWebSocket()` 已足够完成握手；不额外启动 vendored WebSocket Server。

## 2. 线协议

### 2.1 连接

```
GET /ws/ui?last_seq=<可选> HTTP/1.1
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Version: 13
Sec-WebSocket-Key: ...
X-Api-Token: <后端 token，可空>
```

- 复用 60715；`ui/nsh.json` 当前已授权 `127.0.0.1:60715`，WebSocket 握手按 HTTP 授权检查（实测确认）。
- 握手前校验 token；失败返回 HTTP 401，不升级。
- 校验 `Sec-WebSocket-Version` 必须为 13；不是则 HTTP 426。
- 只接受 `GET /ws/ui` 的 Upgrade；其它路径的 Upgrade 返回 400/404。

### 2.2 消息类型

**服务端 → 客户端**

首次连接：

```json
{"v":1,"type":"hello","protocol":2,"server":"automation","seq":123}
{"v":1,"type":"snapshot","status":{...},"tasks":[...],"seq":123}
```

状态/日志事件：

```json
{"v":1,"type":"event","seq":124,"event":"log","data":{"kind":"log","time":"...","level":"info","message":"..."}}
{"v":1,"type":"event","seq":125,"event":"status","data":{"kind":"status","time":"...","status":{...}}}
```

命令结果：

```json
{"v":1,"type":"result","id":12,"ok":true,"data":{...}}
{"v":1,"type":"result","id":13,"ok":false,"error":"..."}
```

心跳：服务端可发送 WebSocket ping；客户端自动 pong。若客户端不实现自动 pong，则用文本 `{"v":1,"type":"ping"}` 作为应用层心跳（v1 两者都兼容）。

**客户端 → 服务端**

```json
{"v":1,"id":1,"cmd":"status"}
{"v":1,"id":2,"cmd":"connect","args":{"serial":"mumu:0"}}
{"v":1,"id":3,"cmd":"start","args":{"task_id":"farm","opts":{"times":"1","strategy":"auto"}}}
{"v":1,"id":4,"cmd":"stop"}
{"v":1,"id":5,"cmd":"reload"}
{"v":1,"id":6,"cmd":"capture"}
{"v":1,"id":7,"cmd":"set_preview","args":{"enabled":true,"interval_ms":5000}}
{"v":1,"id":8,"cmd":"set_log","args":{"enabled":true,"limit":200}}
{"v":1,"type":"resume","last_seq":123}
```

规则：

- `id` 由客户端自增，服务端原样回传；
- `start` 的 `opts` 是字符串到字符串的对象，与现有 REST `/api/tasks/start` 的 opts 语义一致；
- 大配置/大对象仍可走 REST；WS 命令建议控制在 64 KiB 内；
- `stop` 可随时发送，服务端应尽快处理；
- `set_preview` 按会话订阅/退订实时画面（默认关闭）：`enabled` 为布尔值，`interval_ms` 可选（默认 5000，范围 500~60000，约 5 秒/帧）。未订阅的会话不接收二进制帧与 frame 事件，也不计入引擎帧消费者计数；断线自动退订。另：`/api/events` 的 SSE 默认不再订阅帧事件，需要时显式带 `?frames=1`。
- `set_log` 按会话订阅/退订 **UI 日志事件**（默认开启）：`enabled` 为布尔值，`limit` 可选（默认 200，范围 0~500）。关闭后该会话不再收到 `log` 事件（仍可收到 status/frame），开启时 result 的 data 附带 `logs` 数组（最近 limit 条 UI 日志，含 `id/time/level/message`），随后继续实时推送；断线自动失效。UI 隐藏/最小化时发送 `enabled:false`，重新显示时发送 `enabled:true,limit:200` 拉取最新 200 条并按 id 去重合并。
- **日志通道**：WS/SSE/事件环只包含 UI 通道日志（任务进度、成功/失败、可操作警告），不再包含 debug、`[perf]`、点坐标/识别分数/决策 trace 等技术日志；技术日志（以及全部日志的完整副本）写入日志文件 `logs/automation-server.log`（默认单文件 10MB，按大小轮转保留 `*.1`~`*.3`，可用 `-log-file` 覆盖；automation-mcp 默认 `logs/automation-mcp.log`）。

### 2.3 二进制帧

服务端 → 客户端：WebSocket binary message：

```
byte 0       = 1（JPEG 帧）
byte 1..9    = 大端 u64 frame_seq
byte 9..end  = JPEG 字节
```

客户端解析后：

- 用 `Blob([jpeg], {type:"image/jpeg"})` 生成 URL，交给 `<Image src>`；
- 旧的 Blob URL 及时 `URL.revokeObjectURL`；
- 按 `frame_seq` 去重；默认连接不推帧，客户端通过 `set_preview` 订阅后按预览间隔（默认 5000ms）接收新帧；`capture` 命令仍可单次抓帧返回二进制帧。

### 2.4 重连与补发

- 客户端记录最后收到的 `seq`；
- 重连 `/ws/ui?last_seq=<seq>`，服务端先发 `hello` + `snapshot`，再从事件环补发 `seq` 之后的状态/UI 日志（受会话 `logs_enabled` 控制）；UI 日志历史以 `set_log` 返回的最新 200 条为准；
- 事件环不足或 `last_seq` 过旧时只发 snapshot + 最新帧，客户端接受状态跳变；
- 画面不做历史回放，只发最新帧。

## 3. 后端设计

### 3.1 HTTP Upgrade

文件：`framework/protocol/http_server.zig`

- 新增 `api.ui_ws_route = "/ws/ui"`（`framework/protocol/api.zig`）；
- `handleConnection` 在 token 校验后、普通路由前处理 Upgrade：
  - `req.upgradeRequested()` 必须是 `.websocket`；
  - 校验 path 与 `Sec-WebSocket-Version`；
  - `req.respondWebSocket(.{ .key = key })`；
  - 调用 `ui_ws.run(ctx.cfg.engine, ctx.cfg.notify, &ws, last_seq)`；
  - WebSocket 会话结束后函数返回，原 `stream.socket.close` 仍由 defer 执行。
- 解析 `last_seq` 查询参数；无则从当前 `engine.lastEventId()` 开始。
- 不改变现有 REST/SSE 路由。

### 3.2 UI WebSocket 会话

新增文件：`framework/protocol/ui_ws.zig`

- `run(engine, notify, ws, last_seq)`：
  - 发送 `hello`、`snapshot`；
  - 启动事件线程（`eventLoop`）；
  - 当前线程读取客户端文本消息，解析命令并回复；
  - 断开时停止事件线程并 join。
- 会话写操作（命令结果、事件、帧）统一走 `write_mutex` 或单写线程，禁止多线程直接并发写 `std.http.Server.WebSocket`。
- 命令集 v1：
  - `status`、`devices`、`tasks`
  - `connect`（serial）
  - `start`（task_id + opts，映射到 `task_farm.FarmOptions`）
  - `stop`
  - `reload`
  - `capture`（触发/读取当前 JPEG）
- `start` 会调用 `Engine.startTaskOpts`；v1 在会话线程同步执行，返回后继续读命令。若后续需要 start 期间即时 stop，再引入命令 worker 队列。
- 命令结果中的 `data` 使用原始 JSON 片段包装，不重复解析/字段拷贝。
- 大命令限制：`std.http.Server.WebSocket.readSmallMessage` 要求单帧且不超过输入缓冲；将 `handleConnection` 读缓冲提高到 64 KiB，更大配置走 REST。

### 3.3 事件总线

文件：`framework/engine/engine.zig`

- 新增 `event_cond: std.Io.Condition`；`appendEventLocked` 追加后 `signal`；
- 新增 `waitEventAfter(cursor, alloc, timeout_ms) !?EventCopy`：持锁等待事件，超时返回 null；事件到达立即返回；
- SSE `framework/protocol/sse.zig` 改用 `waitEventAfter`，去掉 200ms 轮询；
- 新增 `latestFrameCopy(&seq) ?[]u8`：复制最新 JPEG（任务运行时直接缓存，不重复截图）；
- 保留现有事件环 512 条与 `Last-Event-ID` 语义。

### 3.4 二进制帧发送

- 事件线程收到 `frame` 事件时调用 `latestFrameCopy`；
- 仍使用现有 `frameAdapter` 的 180ms 节流（后续可按实测调到 100ms）；
- 帧消息使用 `ws.writeMessageVec(&[_][]const u8{ header, jpeg }, .binary)`；
- 背压 v1：帧发送失败或队列积压时丢帧保新；日志/命令结果不丢。首版可同步发送，后续若卡顿再引入有界队列。

## 4. 前端设计

### 4.1 传输客户端

文件：`ui/src/api.ts`、`ui/src/types.ts`（新增 `UiSocket`/协议类型）

- 使用 `nsh/websocket.connect(url, { headers: { "X-Api-Token": token } })`，不要用全局 `WebSocket`（后者不能带 token 握手头）；
- `ws://127.0.0.1:60715/ws/ui?last_seq=...`；
- 文本 JSON 解析；二进制 `Uint8Array` 按 `[1][u64 seq][jpeg]` 解析；
- 断线指数退避重连（1s → 2s → 4s，上限 15s），带 `last_seq`；
- 保留现有 REST/SSE 客户端作为 fallback。

### 4.2 store 接入

文件：`ui/src/store.ts`

- 增加真实/Mock 模式：
  - 启动时尝试 WebSocket；连接成功后进入真实模式；
  - 连接失败显示离线徽标，任务操作回退 REST（或保持 Mock 仅用于无后端测试）；
  - 现有 UI 测试继续在无后端环境使用 Mock。
- WebSocket 事件处理：
  - `snapshot.status` → `status`；
  - `event.status` → `status`；
  - `event.log` → `logs`（沿用 `LOG_LIMIT=300`）；
  - binary frame → `frameUrl` / `shotSeq`（新增 signal）。
- 命令：
  - `startTask` 真实模式发送 `start`（task_id + 当前 opts）；
  - `stopTask` 发送 `stop`；
  - `connectDevice` 发送 `connect`；
  - `captureFrame` 发送 `capture`；
  - `reloadTemplates` 发送 `reload`；
  - 命令带 id，UI 维护 pending/error；同时保留 REST 调用 fallback。
- 现有 Mock 驱动逻辑保留为 fallback，避免无后端测试失效。

### 4.3 预览

文件：`ui/src/components/MonitorPane.tsx`

- `MockGamePreview` 改为 `GamePreview`：
  - 有 `frameUrl` 时显示 `<Image src={frameUrl}>`；
  - 没有时保留占位；
  - 新帧到达时旧 Blob URL revoke；
  - 沿用现有 `previewMotion` 动效与 `帧#` 徽标。

## 5. 兼容与安全

- REST 全部保留；SSE 保留；`/api/screenshot` 保留；
- MCP stdio 不受影响；
- token 通过 WebSocket 握手 header 传递；token 为空时行为与现有 REST 一致；
- 不新增端口；继续默认 `127.0.0.1:60715`；
- 端口顺延到 60717+ 的 UI 发现问题仍按现有计划单独处理（WS 复用同一实际端口即可）；
- 不改 UI 现有的通知设置 REST 调用；通知面后续再迁入 WS。

## 6. 实施阶段

1. **P0 后端骨架**
   - `api.ui_ws_route`；
   - `http_server` Upgrade；
   - `ui_ws.zig` hello/snapshot/status/connect/stop；
   - `engine` waitEvent/latestFrame；
   - `zig build`。
2. **P1 命令与事件完整**
   - start/reload/capture；
   - 事件转发、二进制帧、心跳；
   - SSE 改用事件等待。
3. **P2 UI 接入**
   - `UiSocket` 客户端；
   - store 真实模式；
   - MonitorPane 真帧；
   - `nsh check` / `nsh test`。
4. **P3 验证与加固**
   - Node/NSH 测试客户端完成握手、命令、事件、二进制帧；
   - 真实 MuMu 任务中验证控制/实时性；
   - 更新 `PLAN.md` 与 `docs/feishu.md`（如涉及）等文档。

## 7. 风险与边界

- `std.http.Server.WebSocket.readSmallMessage` 不支持分片/压缩，输入缓冲限制 64 KiB；大配置仍走 REST；
- 当前 HTTP 服务是每连接一线程，WS 会话会长期占用一个线程；单 UI 客户端可接受；
- 事件环 512 条可能被高频 frame 事件占用；后续可拆分 frame 与 log 环；
- `start` 同步执行期间无法即时处理 `stop`，v1 接受，后续引入命令队列；
- 端口顺延/自动发现仍未解决，WS 使用 UI 当前配置的 base URL；设置页已提供「重新连接」；
- 通知设置页仍走 REST（不属于任务主链路），后续可迁入 WS；
- 未跑全量 `zig build test`，按项目纪律只做构建与针对性验证（除非用户指定）。

## 8. 验证记录（2026-12-15）

- 后端：`zig build --prefix <临时目录>` 通过（默认 `zig-out/bin/automation-mcp.exe` 被运行中进程占用，使用临时 prefix）。
- WebSocket 握手：Node 全局 WebSocket 连接 `ws://127.0.0.1:60726/ws/ui?last_seq=0`，收到 `hello`、`snapshot`、历史 `log` 事件；`status` / `stop` / `reload` 返回正确；未知任务 `start` 返回 `ok:false`。
- 二进制帧：`capture` 返回 binary，首字节 `1`、大端 u64 `seq`、JPEG magic `FF D8`。
- SSE：改造后在 `/api/events` 首次连接仍立即收到 `status` 帧。
- NSH：`cd ui; nsh check` 通过；`nsh build App.tsx` 通过；临时真实模式测试（启动 60715 后端）通过，设置页显示「实时模式」。
- NSH 全量测试：4 passed / 1 failed；失败为既有设置弹窗居中布局断言（`App.test.tsx:138`），与 WebSocket 改动无关。
- 未跑 `zig build test`；未在真实 MuMu 任务中跑完整控制/帧链路。
