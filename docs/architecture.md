# 架构：Automation Core + Game Pack + Extension Registry

## 分层

```text
Host（games/fgo/host/automation-server / automation-mcp）
  ├─ Framework（framework/，游戏无关内核）
  │    Device / Vision / Context / Engine / FlowRuntime / NativeRegistry / Notify / Protocol
  │    Extension：game_pack + capability/event/status 注册表 + GameHost + host_runtime
  └─ Game Pack（games/<id>/，游戏相关）
       game.json / templates / tables / cards / assets / core Zig 模块 / native 模块 / shared+battle Lua / <task> Lua / gen
```

- **Framework 零游戏引用**：不 import games/，不出现 FGO 字段、任务 id、模板名或游戏文档路径。构建上 Framework 是 `neo_fgo` 模块，FGO 游戏包是独立的 `neo_fgo_game` 模块（只依赖 `neo_fgo`）。
- **任务两种写法**（LuaJIT 为主）：
  - Lua 任务：`games/fgo/<task>/{meta.lua,init.lua,*.lua}` → `zig build build-lua` 合成 `dist/<task>.lua` + `.json`；通用积木在 `shared/`，战斗引擎/策略在 `battle/`；改流程/策略无需编 Zig。
  - Zig native：只读图像识别/数据查询、设备控制、`fgo.battle-once` 外部契约及少量原生薄能力（preview/close-game/screenshot）；Lua host 通过 `H`/`Act`/`Svc` 调用。
- 参考 MaaFramework 的 Core/Custom 分层与受控 Context 思路，但不采用 Pipeline JSON；参考 NSH 的“原生模块 + 脚本运行时 + 类型契约 + capability 白名单 + 热更新”思路，但不引入 Rust UI 宿主。

## 当前实现（2026-12-18）

### 通用扩展层（framework/extension）

- `framework/extension/registry.zig`：
  - `Capability` / `CapabilityRegistry`：命名能力（id/title/description/schema/emits_events + handler），重复 id 拒绝注册；`Engine.invokeCapability` 统一调用。
  - `EventKind` / `EventRegistry`：通用字符串事件 kind + 显示标签；框架初始化注册核心事件 `start/stop/error/progress`，游戏包可注册（FGO 注册 `ap` = 体力）。
  - `StatusProvider`：游戏扩展写不透明 `game.state` JSON。
  - `Lifecycle`（on_connected/on_task_finished/on_shutdown）、`LogObserver`、`ContextInit`：通用生命周期/日志/上下文扩展回调。
- `framework/extension/host.zig`：`GameHost` 薄门面，游戏包在 `install(host)` 中注册任务/能力/事件/状态/上下文/生命周期/日志观察者/预载模板。
- `framework/engine/engine.zig`：只保存通用核心状态 + 扩展注册表；`statusJson` 输出核心字段 + `game:{id,state}`；`gameJson` 输出能力与事件目录；不再含 AP/体力/编队画像/预载模板/区域/日志嗅探逻辑。
- `framework/engine/scheduler.zig` + Engine 集成（引擎级定时排程）：`<安装目录>\scheduler.json` 持久化（最多 64 条），支持 `interval`（每 N 分钟）与 `daily`（本地 `HH:MM,HH:MM`，按 `utc_offset_minutes` 换算，默认 UTC+8）；`automation-server` 启动 1 秒 tick、1MB 栈工作线程（`Engine.startScheduler()`，仅此进程启动，MCP 调试实例不启线程避免抢设备）；仅当 `!isTaskRunning()` 且设备已连接就绪时取到期任务调用 `startTaskJson`，启动失败记录 `last_error` 并 30 秒后重试，同一时刻只运行一个任务；任务运行中/设备未就绪时保持到期排队。
- `framework/engine/context.zig`：仅通用 Context/CancelToken；通过 `user_data` + `user_data_deinit_fn` 挂载游戏任务扩展（FGO 的 `TaskState` 保存编队画像与上报 hooks）。
- `framework/engine/game_pack.zig`：解析 `game.json`（id/displayName/apiVersion/templates/ocr/tables/region/preloadTemplates/legacyDataDirs）。
- `framework/host.zig`：通用 host 辅助（`shrinkStdIoStack`、`resolveGame` 解析 game pack、`applyGamePack` 应用身份/区域/预载/旧配置迁移）。
- `framework/app_paths.zig`：便携式数据目录 = 安装目录（exe 同目录）；启动时从旧 `%LOCALAPPDATA%\automation\`（含 `features/`）、清单 `legacyDataDirs` 与旧 CWD 的 `servant_inventory*.json` / `servant_details*.json` 一次性 copy-if-missing 迁移。`ui_settings.json` 由 `framework/engine/ui_settings.zig` 管理，`GET/PUT /api/ui-settings` 供 UI 持久化主题/后端地址/任务默认项/最近关卡等。

### 协议与扩展接口（v2）

- 协议版本：`protocol_version = 3`；`GET /api/version` 返回 protocol=3（`PerfSample`/`PerfStats` 已泛化为通用 `cycle` 周期/阶段数组）。
- 鉴权：请求头 `X-Api-Token`（含 CORS allow-headers）；REST/SSE/WS 同一令牌。
- 任务目录 REST：`GET /api/tasks`（及 MCP `list_tasks`、UI WS `snapshot.tasks`）合并 native 薄任务（preview/close-game/screenshot）与全部 Lua 任务（id 即任务目录名）；透传 description/group/options 与可选 `phase`/`hint`/`confirm_text`；`OptionDef` 追加可选 `section`/`advanced`/`choice_titles`。UI 侧 Mock 目录由 Zig 工具 `dev/sync_ui_tasks.zig`（`zig build sync-ui-tasks`）从 `games/fgo/*/dist/*.json` 生成 `ui/src/taskCatalog.generated.ts`，真实模式由 `/api/tasks` 驱动并按 task schema 对齐选项默认值。
- 定时排程 REST：`GET /api/scheduler` 返回 `SchedulerState`（`version/running/jobs`，DTO 与 `ui/src/types.ts` 镜像）；`POST /api/scheduler/job`（新增/更新，`opts` 对象优先或 `opts_json` 对象串）、`/api/scheduler/delete`、`/api/scheduler/enable`、`/api/scheduler/run`（请求立即执行一次，设备空闲时下次 tick 启动）。MCP 对应 `scheduler_list/upsert/delete/set_enabled/run_now`；UI 设置弹窗内 `SchedulerSettings` 面板提供列表/编辑/启停/立即运行/删除，任务 ID 来自任务目录下拉并按所选任务选项 schema 生成表单（保留 JSON 高级模式）。
- `GET /api/game`：返回 `{id, displayName, capabilities:[...], events:[...]}`，供 UI/MCP 发现。
- `Status` JSON：通用核心字段 + `game:{id,state}`（FGO 状态由 `games/fgo/native/runtime.zig` 的 status provider 提供）。
- UI WS：`hello.protocol=2`、`server="automation"`；命令面保留核心命令，新增通用 `invoke`（`args:{capability,args}`），游戏命令（如 `probe_ap`）由能力注册表分派。
- `POST /api/admin/reload` / WS `reload` / MCP reload 工具：核心模板计数 + 通用 `strategies` 计数 + `game` 扩展对象（FGO 返回 `interlude_strategies/quest_strategies`）。
- 通知：事件 kind 为字符串；`notify.zig` 不枚举游戏事件；飞书渠道按消息 label/事件注册表标签显示（FGO 的 `ap` 标签“体力”来自注册表）；默认通知事件为 `start/stop/error/progress`。
- `framework/protocol/http_extension.zig` 保留 REST 资源路由扩展；`mcp_extension.zig` 保留 MCP 工具扩展，并支持游戏包贡献 `skills` 文档；框架不再硬编码具体游戏文档路径。
- `framework/flow/lua_vm.zig` / `lua_lib.zig` / `lua_bridge.c`：通用 LuaJIT VM 封装与 `flow_lua.dll` 动态加载；`native_registry.zig` 注册 native 任务/查询供 Lua host 白名单调用。Lua 任务协议、分层与宿主 API 见 [flows.md](flows.md)、[lua-migration-plan.md](lua-migration-plan.md)。

### FGO 游戏包（games/fgo）

- `games/fgo/core/`：全部 FGO 战场/任务/表/编队/导航逻辑 + `team.zig`（TeamProfile/TeamNeed/TaskState 与上下文扩展 helpers）。
- `games/fgo/native/`：
  - `runtime.zig`：FGO 运行时状态（AP/等级/苹果/编队画像，独立 mutex）、状态 provider、上下文初始化/释放、日志观察者、`probe_ap` 能力、终端 HUD 探测线程（由 Engine 通用后台门控协调）、连接/任务结束/关闭生命周期。
  - `module.zig`：`install(host)` 创建 Runtime 并注册 native 任务与任务表；`tasks.zig` 注册任务 runner 与策略重载回调（返回 `StrategyReload{count,extra_json}`）。
  - `http_routes.zig`（编队/图鉴 API）、`mcp_tools.zig`（编队/攻略/识别探针 + templates 文档 skill）、`task_defs.zig`。
- `games/fgo/host/`：`server_main.zig` / `mcp_main.zig` 薄组合根；默认 game dir 优先 `<exe目录>/games/fgo`（开发布局回退 `<exe目录>/../../games/fgo`），通过 `GameHost` 接入；旧 `%LOCALAPPDATA%\fgo-next\{notify.json,formations.json}` 由清单 legacyDataDirs 迁移到安装目录。
- `games/fgo/game.json`：templates/ocr/tables 相对路径 + `region="cn"` + `preloadTemplates` + `legacyDataDirs`。
- 资源仍自包含：`templates/`、`cards/`、`tables/`、`features/`、Lua 任务产物 `<task>/dist/`；顶层 `assets/` 仅保留共享 OCR（`assets/ocr/`）。
- 命名：exe `automation-server.exe` / `automation-mcp.exe`；DLL `automation_stb.dll` / `automation_opencv_shim.dll` / `flow_lua.dll`；环境变量 `AUTOMATION_*`。

### 其它约定

- `flow_lua.dll`（LuaJIT 2.1，经 ziglua 从源码构建）是零拷贝 lane 脚本运行时桥接层：宿主写共享内存 `i32/f64/bytes` lane，脚本经预绑定 FFI cdata 直读直写动作 lane；同 VM 热重载（`STATE` 保留、失败保留旧模块）、allocator 内存上限、看门狗 + `LUAJIT_ENABLE_CHECKHOOK` 超时/取消中断。Lua 任务由 `games/fgo/core/lua_engine.zig` 加载 `<game_dir>/<task>/dist/<task>.lua`，`lua_host.zig` 提供 FGO `H`/`Act`/`Svc` 宿主面；`battle_runner.zig` 在独立 VM 中加载 `battle/dist/battle.lua` 并执行 `fgo.battle-once` 契约（返回 1=获胜）。
- `TemplateStore` 支持 `<name>.meta.json` 阈值；匹配不隐式回退 0.05，必须显式参数或 meta；模板 reload 在任务运行中排队到任务边界。
- MCP `list_flows` / `reload_flows` / `reload_strategies` 为兼容保留（Lua 任务在 step 边界自动热重载，无 JS 流程注册表）；技能资源 URI 为 `automation://skills/<id>`。

## 迁移阶段状态

- Phase 0–3 历史阶段（QuickJS/TS runtime/capability/模板 meta/热重载）：已由 LuaJIT 全量迁移取代（2026-12-23）；27 个流程迁至 `games/fgo/<task>/`，策略迁至 `games/fgo/battle/strategies/`。
- LuaJIT 迁移 P0–P4：全部完成（2026-12-23；构建/分层校验/离线检查/UI 目录同步/QuickJS 与旧 Zig 战斗运行时退役；`fgo.battle-once` 已切换 Lua 战斗引擎 `battle/dist/battle.lua`）；详见 [lua-migration-plan.md](lua-migration-plan.md)。
- 第二游戏包 `games/demo_game/`：最小 game pack（模板）保留；host 支持 `-game <dir>`。
- Phase 3a/3b：资源与 Core 抽离、`src/`→`framework/`、游戏资源收敛到 `games/fgo/`（见 PLAN.md 历史进度）。
- **能力注册表与协议 v2（2026-12-18）**：新增 `framework/extension/{registry,host}.zig`、`framework/{host,app_paths}.zig`、FGO `runtime.zig` 与 `team.zig`；`main/mcp_main` 迁至 `games/fgo/host/`；移除 Framework 中全部 FGO 类型/字段/HUD/AP/编队/预载/区域/日志嗅探/流程类型；协议升 v2（Status.game、/api/game、WS invoke、reload game 对象、X-Api-Token、automation URL/品牌/数据目录）；UI 改为读 `status.game.state`、调用 capability、事件目录来自 `/api/game`；DLL/环境变量/开发脚本/技能/文档同步改名。验证见 PLAN.md 最新进度条目与临时 prefix HTTP/MCP/WS 回归。
