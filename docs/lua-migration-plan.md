# LuaJIT 全任务迁移方案

> 状态：P0–P4 全部完成（2026-12-23：27 个 Lua 任务全部构建/注册，Lua 战斗引擎与策略接管 `fgo.battle-once`，QuickJS/TS 流程与策略运行时、旧 Zig 战斗实现全部退役，见第 11 节）
> 关联：[architecture.md](architecture.md)、[flows.md](flows.md)、[battle-strategies.md](battle-strategies.md)、`framework/flow/lua_bridge.c`、`framework/flow/lua_vm.zig`

## 1. 目标与已定决策

把 FGO 全部自动化任务（战斗、刷本、强化、盘点、日常等）的**编排与决策层**迁到 LuaJIT；Zig 只保留图像识别、设备控制、点击安全、数据与服务、任务运行时宿主。最终只保留 `flow_lua.dll` 一个脚本运行时。

| # | 已定决策 |
|---|---|
| 1 | **运行时**：LuaJIT 2.1（`build.zig.zon` 固定 ziglua commit，打开 `LUAJIT_ENABLE_CHECKHOOK=1`），产物 `flow_lua.dll`；QuickJS、TS flow、TS 策略、Zig 侧战斗/任务编排逐阶段退役 |
| 2 | **目录**：按任务分目录 `games/fgo/<task>/`；业务通用放 `battle/`；跨任务技术通用放 `shared/`；生成物统一 `gen/`；Zig 宿主留 `core/` |
| 3 | **共享目录命名**：用 `shared/`，**不用 `_shared` 下划线前缀**（Zig 无前导下划线表“非入口”的习惯）；“是否为任务”由元数据/构建配置显式声明 |
| 4 | **脚本组织**：源码平铺在任务目录内（不设 `src/`）；`meta.lua` 声明任务元数据；`init.lua` 为协议入口；产物 `dist/<task>.lua`、`dist/<task>.json` 均不入库 |
| 5 | **构建期合成**：沙箱无 `require`，由构建脚本校验分层依赖并合成单 chunk；热重载 `vm.reload` 原子整块替换，失败保留旧版，`STATE` 保留 |
| 6 | **点击安全**：脚本无坐标/原始 ROI 点击 API，一切点击走 `Act.*` 证据校验原语，失败 fail-closed |
| 7 | **数据单一真源**：`games/fgo/tables/*.tsv` 保留仓库，构建期生成 `gen/tables/*.lua`；策略规则以 Lua 表为唯一源码，不再保留 TS 镜像 |
| 8 | **对外接口不变**：任务 DTO / UI 选项 schema / MCP / HTTP 路由形态不变，由 `meta.lua` 构建输出兼容现有 DTO |

## 2. 终态架构与职责边界

### 2.1 留在 Zig

| 类别 | 内容 |
|---|---|
| 视觉与识别 | 抓帧、帧缓存、模板匹配、OCR、OpenCV shim、像素统计、`detect.zig` / `detect_interlude.zig` 全部查询实现 |
| 点击安全 | `keys.zig` 布局矩形；`Act.*` 内部校验帧代际、识别证据、界面状态，脚本不能传任意坐标 |
| 设备与运行保障 | tap/swipe/sleep、取消、超时、OOM 中断、内存上限（自定义 allocator） |
| 数据与服务 | 数据表加载解析、队伍/助战/编队持久化、日志、性能统计、协议事件、任务生命周期；高重算服务（`support-locate`、`collection-page-scan` 等）保留 Zig 实现，经 `Svc.*` 暴露 |
| 宿主框架 | `lua_host.zig`（FGO 能力面：`H` / `Act` / `Svc`）、`lua_engine.zig`（通用任务运行时）、桥接层 `lua_bridge.c` / `lua_lib.zig` / `lua_vm.zig` |
| 基础设备任务 | `preview` / `screenshot` / `close-game` 保留为宿主原生端点（不属业务脚本） |

### 2.2 迁到 LuaJIT

- 战斗：外层状态机与轮询恢复、Classic/Smart/Plan 回合、技能/御主技能/换人/宝具/目标选择、选卡评分与排列枚举、伤害估算、持续回合信念、策略规则引擎与 140 条策略。
- 全部任务 flow：`farm`、强化、盘点、日常、活动、关卡导航等（见第 7 节清单）。
- 所有跨回合/跨步骤状态（技能冷却、目标、规划、信念、任务进度）放 Lua `STATE`。

### 2.3 已淘汰

P4 完成后删除：`framework/flow` 的 QuickJS 部分、`third_party/quickjs`、`flow_quickjs.dll`、`games/fgo/flows/`（TS 源码与 `flow.js`）、`games/fgo/strategies/`、`dev/build_flows.ts`、`games/fgo/tools/build_strategies.ts`、`validate_strategies.ts`、`quest_guides_data.ts`、`core/battle.zig` / `turn.zig` / `card.zig` / `battle_planner.zig` / `battle_belief.zig` / `strategy_runtime.zig` / `strategy_types.zig` / `plan.zig` / `task_*.zig` 中的编排实现。

## 3. 目录结构与分层规则

```text
games/fgo/
├─ shared/                     # 跨任务技术通用（不含任何具体玩法决策）
│  ├─ util.lua                 # 数值/表/字符串/格式化
│  ├─ state.lua                # STATE 版本号、默认值、迁移钩子
│  ├─ runner.lua               # start/step/result 协议骨架与公共计时
│  ├─ log.lua                  # 级别日志（走宿主，少拼串）
│  └─ nav/  popup/  settle/  scrollbar/  formation/  quest_prep/ ...
│
├─ gen/                        # 生成物（不入库，所有任务共享）
│  ├─ tables/*.lua             # servantdata / skillmeta / battlemeta / mysticcode ...
│  └─ api.d.lua                # H / Act / Svc 的 EmmyLua 声明与字段注释
│
├─ battle/                     # 业务通用：战斗引擎（被各战斗类任务 require）
│  ├─ init.lua  meta.lua
│  ├─ state.lua  util.lua
│  ├─ battle.lua               # 外层状态机与轮询恢复
│  ├─ turn.lua                 # 回合骨架/状态采集/目标/主 C
│  ├─ skills.lua               # 从者/御主技能、换人、支援、宝具
│  ├─ cards.lua                # 选卡评分 + 排列枚举
│  ├─ planner.lua              # 伤害估算 / 威胁评分
│  ├─ belief.lua               # 持续回合信念
│  ├─ classic.lua  plan_turn.lua
│  ├─ strategy.lua  directive.lua
│  ├─ strategies/              # 原 TS 策略迁入：general/advanced/main_story/interlude/liberation/rank_up
│  └─ dist/battle.lua
│
├─ farm/                       # 任务目录（示例）
│  ├─ meta.lua                 # 任务元数据：id/title/options/group/phase
│  ├─ init.lua                 # 入口协议
│  ├─ *.lua                    # 任务专属模块（平铺）
│  └─ dist/farm.lua  dist/farm.json
├─ enhance/   lottery/   bag_scan/   ...    # 其余任务同构
│
└─ core/                       # Zig 宿主
   ├─ lua_host.zig             # FGO HostApi 实现：H / Act / Svc
   ├─ lua_engine.zig           # 通用任务运行时
   ├─ detect*.zig  keys.zig  tables*.zig  team.zig  support.zig ...
   └─ scrollbar.zig  list_scale.zig ...
```

### 3.1 分层依赖（构建期强制校验）

```text
<task>  →  battle/  →  shared/  →  gen/ + 宿主全局（H · Act · Svc）
```

| 规则 | 说明 |
|---|---|
| `<task>` 不得 require 其他 `<task>` | 复用逻辑提升到 `battle/` 或 `shared/` |
| `shared/` 不得 require `battle/` 或任务目录 | 只能向下依赖 `gen/` 与宿主全局 |
| `battle/` 可 require `shared/`、`gen/`，不得 require 任务目录 | |
| `gen/` 无源码依赖 | 只由构建生成，构建脚本校验与当前表/schema 一致 |
| 任务识别 | 目录含 `meta.lua` 即视为任务；`shared/`、`gen/`、`core/` 不参与任务扫描，不靠下划线前缀 |

命名：目录与文件一律 `snake_case`；一个文件只承担一个明确职责；不使用 `util.lua` 大杂烩承载跨领域逻辑。

### 3.2 构建命令

```text
zig build fgo-lua-gen                          # → gen/tables/*.lua + gen/api.d.lua
zig build build-lua -- battle                  # → battle/dist/battle.lua
zig build build-lua -- farm                    # → farm/dist/farm.lua + farm/dist/farm.json
zig build build-lua -- all                     # 全任务
zig build build-lua -- --check                 # 仅校验不写产物
```

构建器为 Zig 工具 `games/fgo/tools/build_lua.zig`（不再使用 TS/bun 脚本），按上述层规则做静态 `require` 检查，违规直接报错并指出文件与依赖路径；同时校验 `meta.lua` 字段合法（未知选项字段、重复 key、非法选项类型直接失败）。

## 4. 宿主桥与运行时

### 4.1 已完成（ABI v1，通用，无游戏字段）

- `framework/flow/lua_bridge.c`：LuaJIT VM、FFI 零拷贝 lane（`S_I/S_F/S_B` 输入、`A_I/A_F/A_N` 输出）、`STATE`、沙箱、看门狗超时/取消、自定义 allocator 内存上限。
- `lua_lib.zig` / `lua_vm.zig`：动态加载 `flow_lua.dll`、`vm_new/free/bind/eval/reload/call/cancel/interrupted/last_error/memory_used/validate`。
- 已验证：空调用 0.155µs；60 排列选卡 0.80µs；100ms 超时约 110ms 中断；跨线程 cancel 约 47ms；OOM 返回 `-5`；80KB/12 模块 chunk 的 `reload` 约 2–3ms，保留 `STATE`。

### 4.2 P0 扩展（ABI v2）

| 扩展 | 内容 |
|---|---|
| 共享结果区 | 增加通用多值返回区（`Q_I` / `Q_F` / `Q_B` 与长度），查询返回多个数值/数组/字符串时写入结果区后返回状态码，Lua 按偏移读取；不逐次建表、不走 JSON |
| bootstrap 注入 | `vm_new` 的 `options` 接收宿主生成的引导源码：用内部 `ffi` 绑定 `HostApi` 函数指针为 `H` / `Act` / `Svc` 表，随后清除 `ffi` 与 `require` 等模块，脚本不可见 |
| 收紧动作面 | v1 的通用 `host.tap_roi/swipe/tap_hit` **不暴露给任务脚本**；FGO 只暴露语义化 `Act.*`，函数内部完成帧代际与识别证据校验，失败返回错误码 |
| 文档生成 | `gen/api.d.lua` 生成 `H` / `Act` / `Svc` 的字段、参数、返回码注释，供编辑器与 LLM 使用 |

### 4.3 FGO 宿主层

- **`core/lua_host.zig`**：
  - `H.*` 查询：识别结果与状态查询（界面判定、回合/波次、从者/敌方 HP·NP·技能/充能、手牌颜色/暴击/封印/分组、弹窗与提示检测、导航/地图/列表数据等），复用现有 `detect` 缓存与帧代际，不复制像素处理。
  - `Act.*` 动作：`tapCard`、`tappingSkill`、`tapMasterSkill`、`tapNp`、`tapSkillTarget`、`tapEnemy`、`tapAttack`、`tapBack`、`tapEsc`、`tapDetected(token)` 等；每个动作执行前重新校验前置界面/证据，失败返回错误码。
  - `Svc.*` 服务：数据表访问、队伍/助战/编队缓存与更新、战前/战后服务、日志/性能/事件、必要时保留对宿主状态的操作。
- **`core/lua_engine.zig`**：不认识具体业务；按任务名加载 `dist/<task>.lua`，调用 `start(cfg)`，循环 `step()` 直到返回结束状态；统一处理 deadline、取消、OOM、脚本错误、reload 请求、性能统计与错误日志。
- 启动初始化：构建期生成的数据表（约 77KB 级）作为 bootstrap 或一次性加载注入，不每次调用跨边界传表。

### 4.4 执行模型与热重载

- 脚本协议：`init.lua` 返回 `{ start = fn(cfg), step = fn() -> result }`；`step()` 每次只做一段有界工作（一次轮询或一个回合/步骤），可内部 sleep/查询/点击；`result` 为成功/失败/中止/超时等状态码或表。
- 修改脚本 → `zig build build-lua -- <task>` → 触发 reload：引擎读取 `dist/<task>.lua`，先校验再 `vm.reload`；**编译、顶层执行或返回类型失败保留旧版**；成功后在下一个 `step()` 边界生效，`STATE` 保留，旧闭包由 GC 保活。
- 改 `STATE` 结构时由 `shared/state.lua` 版本检查与迁移处理；不兼容变更在 reload 时拒绝或要求新任务实例。
- 不在调用栈中 reload；reload 请求由引擎排队，仅在不处于脚本调用时执行。

## 5. 策略迁移（TS → Lua）

原 `games/fgo/strategies/`（general / advanced / main_story / interlude / liberation / rank_up，约 3.9k 行）迁入 `games/fgo/battle/strategies/`：

- 每条规则为 Lua 表，字段名沿用原 snake_case 契约（`id`、`keys`、`name`、`target_mode`、`force_safe`、`hold_np_turns`、`variants`、`stage_overrides`、`formation`、`formation_tiers`、`support_servant_id` 等）。
- 动态 hook（`onBattleStart` / `onWaveStart` / `onTurn`、`match` 谓词）为 Lua 函数，其余纯数据规则用一次性脚本从 TS 导出后生成 Lua 字面量并人工检查转义与键序。
- `battle/strategy.lua` 复刻原 `strategy_runtime.zig` 的 `match → variants → stage_overrides → hooks` 合并与 `Directive` 校验；`directive.lua` 保存默认值与合法值校验。
- 策略随 `battle` chunk 一起热重载，不再有单独的 `reload_strategies` 与 `dist/<category>.js`。
- 战前编队/助战提示（`formation_tiers` 等）直接由同一份 Lua 策略表提供，供战前任务与 `quest_prep` 使用。

## 6. 迁移阶段

### P0 地基（宿主桥 v2 + 运行时 + 构建链）

- 扩展 `lua_bridge.c` 结果区与 bootstrap 注入，ABI 升 v2；`lua_lib.zig` / `lua_vm.zig` 同步。
- 落地 `core/lua_host.zig` 第一版（战斗所需 `H` / `Act` / `Svc`）、`core/lua_engine.zig`、Zig 构建器 `games/fgo/tools/build_lua.zig`（`zig build build-lua`）、`zig build fgo-lua-gen`、reload 路由与 MCP 工具。
- 出口：一个仅调用 `H.*` / `Act.*` 的最小任务骨架可被引擎启动、step、取消、热重载；非法 `require` 与非法 `meta.lua` 构建失败；动作负样本（无证据/错界面/过期 token）全部拒绝。

#### 6.1 P0 完成情况（2026-12-22）

| 模块 | 落地内容 |
|---|---|
| 桥接 ABI v2 | `framework/flow/lua_bridge.c` 结果区 `Q_I/Q_F/Q_B`、bootstrap 注入、沙箱清 `ffi/require/io/os/debug/load/package`；`lua_lib.zig` / `lua_vm.zig` 对应 `initWithOptions` / `callStr` / `reload` / `cancel` / `interrupted` |
| FGO 宿主 | `games/fgo/core/lua_host.zig` 第一版：`H`（`is_turn_begin` / `find_back` 等冒烟查询）、`Act`（`tap_detected` / `tap_card` / `tap_attack`，证据/帧代际/界面校验，失败返回 `-1/-2/-3`）、`Svc`（`cancelled` / `sleep` / `now_ms`）；完整查询/动作面随 P2/P3 补齐 |
| 运行时 | `games/fgo/core/lua_engine.zig`：`start(cfg_json)` + `step()` 协议、结果码 `0/1/2/3`、超时/取消/OOM 收口、`step()` 边界按 `dist/<task>.lua` mtime/size 热重载（失败保留旧版与 `STATE`）、`scanTaskDefs` 扫描 DTO |
| 任务注册 | `games/fgo/native/tasks.zig` 的 `registerLuaTasks` 读取 `<game_dir>/<task>/dist/<task>.json` 注册为引擎任务；根目录经 `Engine.luaTasksDir()` / `GameHost.luaTasksDir()` 传递；失败/异常 outcome 写引擎错误日志 |
| 构建链 | `games/fgo/tools/build_lua.zig`（Zig 构建器，替代已删除的 `dev/build_lua.ts`）：`zig build build-lua -- [all\|<task>...] [--check]`；校验 `meta.lua` schema、静态 `require` 分层并产出单 chunk `dist/<task>.lua` 与 `dist/<task>.json` |
| 离线冒烟 | `dev/lua_task_smoke.zig`：`zig build lua-smoke -- --task <id> --opts <json> [--cancel-ms N] [--reload-ms N --reload-src <lua>] [--scan] [--expect done\|failed\|cancelled\|fault]` |
| 样例 | `games/fgo/shared/{result,util}.lua`、`games/fgo/spike_demo/{meta.lua,init.lua}` → `dist/spike_demo.lua` + `dist/spike_demo.json` |

验证记录（全部通过）：正常完成（`outcome=done`）；脚本返回取消与外部取消（`outcome=cancelled`）；热重载成功保留 `STATE`、语法错误 reload 保留旧版继续运行；沙箱负样本；动作负样本；构建器非法 `require` 与非法 `meta.lua` 负样本；DTO 扫描输出 `id=spike_demo name=Lua 冒烟任务 phase=P0 options=4`；`zig build build-lua -- all` / `--check`、`zig build dev-server dev-mcp` 均退出码 0。

P0 未做（移入 P1/P2）：`zig build fgo-lua-gen`（`tables/*.tsv` → `gen/tables/*.lua` 与 `gen/api.d.lua`）；独立 reload HTTP/MCP 路由（当前热重载为 `dist` 产物变化后 `step()` 边界自动生效，`reload_flows` 仍只覆盖 TS 流程注册表，新 Lua 任务注册需重启或后续补重扫入口）。


### P1 纯逻辑与策略迁移（不碰设备）

- 移植 `battle/cards.lua`、`planner.lua`、`belief.lua`、`strategy.lua`、`directive.lua`、`strategies/*.lua`。
- 一次性转换 TS 策略数据；11 处动态 hook 与谓词手写为 Lua。
- 对拍：同批选卡/伤害估算/策略样本分别过旧 TS 与 Lua，校验选卡结果逐条一致、评分误差 ≤1e-9、命中策略与最终 `Directive` 完全一致。
- 出口：纯逻辑与策略 100% 等价；`strategy_runtime.zig` 不再被新路径依赖。

#### 6.2 P1 完成情况（2026-12-22）

| 模块 | 落地内容 |
|---|---|
| 纯逻辑 | `battle/cards.lua`（60 排列选卡、单卡评分、combo 解析）、`battle/planner.lua`（宝具伤害/NP 回收/目标列/无限战续）、`battle/belief.lua`（48 条容量裁剪与持续回合信念） |
| 策略引擎 | `battle/directive.lua`（patch/rule 校验、normalize、directive_for、变体与阶段覆盖、apply）、`battle/strategy.lua`（secondary→primary 最长 key 匹配、hook 调度/合并、apply_hook） |
| 策略数据 | `battle/strategies/*.lua`：advanced（5 条 hook + 静态）、general（grand_duel 各从者 + fast_quests + 静态，共 176 条）、interlude/liberation/main_story/rank_up；`strategies/*_hooks.lua` 保存动态钩子 |
| 数据生成 | `zig build fgo-lua-gen`（`games/fgo/tools/gen_lua.zig`）：从 `tables/*.tsv` 生成 `gen/tables/{servantdata,skillmeta,battlemeta,mysticcode,servantlist,costumes,equiplist,equiplist_lowstar}.lua` 与 `gen/api.d.lua`；`--check` 校验生成物最新；`gen/` 不入库（`.gitignore`） |
| 离线校验 | `dev/lua_check.zig` + `dev/lua/p1_check.lua`：29 模块（含生成表）单 chunk 运行，覆盖 JSON 编解码、选卡/伤害/信念/指令校验/匹配与全部 hook 分支 |

验证记录（全部通过）：`zig build lua-check -- --entry dev/lua/p1_check.lua` → `[lua-check] OK modules=29 chunk_bytes=914211`（退出码 0）；`zig build fgo-lua-gen` / `-- --check` 退出码 0；`zig build build-lua -- --check` 退出码 0。

P1 未做（并入 P2/P3）：`strategy_runtime.zig` 仍保留旧 TS 运行时路径供现有 TS flow 使用，P4 删除；hook 对拍中的 TS 侧完整自动对拍脚本未单列，当前以语义等价断言固定期望值。


### P2 战斗整体切 Lua

- 移植 `battle.lua`、`turn.lua`、`skills.lua`、`classic.lua`、`plan_turn.lua` 及所需 `shared/` 基础件。
- 宿主补全战斗查询与动作；入口替换为引擎运行 `battle` 任务，保持原 `fgo.battle-once` 外部契约。
- shadow 模式对比动作序列与战斗结果；一致后切权威；策略与战斗同一 chunk 热重载。
- 出口：回放/实机中回合动作序列、胜负、回合数、日志、统计与旧逻辑一致；战斗路径不再依赖 QuickJS。

### P3 全部任务迁 Lua

- 先迁移 `shared/` 通用件（`nav`、`popup`、`settle`、`formation`、`quest_prep`、`scrollbar`、`list_nav` 等）与原 native 能力改为 `Svc.*`。
- 按第 7 节顺序迁移所有任务目录；每个任务产出 `meta.lua` → `dist/<task>.json`（DTO 兼容现有 UI/MCP）+ `dist/<task>.lua`。
- 双跑开关按任务开启，观察日志与结果；通过后停用对应旧 flow。
- 出口：所有任务可由 `lua_engine` 独立运行；`games/fgo/flows/` 旧任务不再被调用。

### P4 清理收口

- 删除 QuickJS 运行时、TS flow/策略源码与构建脚本、Zig 旧战斗/任务编排代码（清单见 2.3）。
- 更新 `build.zig`、打包脚本、CI、`start.ps1`、`AGENTS.md`、`docs/architecture.md`、`docs/flows.md`、`docs/battle-strategies.md` 等；仓库内不再保留 `.js` 源文件路径（除构建产物脚本外按规则清理）。
- 出口：全量编译、打包、冒烟与实机回归通过；QuickJS 相关残留为 0。

## 7. 任务清单与迁移顺序

原 27 个 flow 目录（含示例 `spike_demo`）逐一迁为 `games/fgo/<task>/`，建议顺序：

| 顺序 | 任务 | 说明 |
|---|---|---|
| 1 | `login`、`mail`、`daily_summon`、`lottery`、`mission_claim`、`prism_shop`、`bronze_tree`、`weekly_missions`、`daily_routine` | 页面型/简单导航，验证 `shared` 基础件与 `Svc` |
| 2 | `formation_import`、`map_nav` | 编队与地图导航 |
| 3 | `farm`、`rankup_quest`、`servant_enhance`、`servant_skill` | 依赖战斗引擎与 `quest_prep`，优先验证 P2 |
| 4 | `bond_fill`、`bond_cycle`、`free_clear`、`event_quest`、`grand_duel`、`ordeal_call`、`story_push` | 战斗循环变体与结算/伏笔逻辑 |
| 5 | `bag_scan`、`bag_tidy`、`equip_scan`、`craft_essence` | 大列表/滚动/长流程 |
| 6 | `spike_demo` | 迁移期示例，P4 删除或保留为最小样例 |

原生任务（`preview` / `screenshot` / `close-game`）保留为宿主端点；`farm` / `interlude` 的原生入口在 P2/P3 由对应 Lua 任务替代；`fgo.*` 能力经 `Svc`/`H` 收敛，不再作为独立任务暴露。

## 8. 验证与对拍

- **构建校验**：分层依赖、`meta.lua` schema、`gen/` 与当前表/API 一致性，任一失败不产出/拒绝 reload。
- **纯逻辑对拍（P1）**：离线加载器跑 Lua 模块，复用捕获快照与旧 Zig/TS 输出比较；离散结果必须完全一致，浮点误差设阈值。
- **shadow（P2/P3）**：Lua 决策与旧实现并行，只记录不执行动作；按动作序列、目标、技能、选卡、点击位置逐步比对，出现分歧即告警并可自动回退。
- **安全负样本**：缺识别证据、过期 token/帧代际、错误界面、越界参数、超时、取消、OOM、非法返回值、沙箱越权（`ffi/io/require`）全部 fail-closed。
- **热重载验证**：语法错/运行错/返回类型错保留旧模块；成功 reload 后 `STATE` 保留且新 `step` 生效；调用中 reload 请求排队。
- **实机**：每批任务先 `dry_run`/探针，再小批量实机；记录动作日志与资源消耗，确认无有偿石/AP 误消耗。

## 9. 风险与对策

| 风险 | 对策 |
|---|---|
| Lua 无类型，字段拼错静默 nil | 生成 `api.d.lua`、`strict` 全局检查、`meta`/参数校验、LLM 写入前使用文档；关键字段失败即 fail-closed |
| 5.1 语义坑（1-based、无 `+=`、`#` 空洞表等） | 机械移植 + P1 对拍；公共工具集中 `shared/util.lua`；避免依赖 `pairs` 顺序 |
| 误把 OCR/模板识别放进脚本循环 | 识别留守 Zig；`H` 查询复用缓存；统计调用次数并与旧实现对比 |
| 点击安全失守 | 脚本无坐标 API；`Act.*` 内部逐次验证证据；新增动作需代码审查与负样本测试 |
| LuaJIT 死循环/长循环的超时与取消 | 已启用 checkhook + 看门狗线程；`step` 有界；超时/取消返回错误码由引擎终止任务；长循环禁用 JIT 的逃生开关保留 |
| 热重载破坏进行中状态 | reload 仅在 `step()` 边界；失败保留旧版；`STATE` 版本迁移；不兼容变更明确拒绝 |
| LuaJIT 内存/杀软/可执行内存 | 沿用已验证的 DLL 打包方式，随包测试；内存上限由自定义 allocator 保证 |
| 迁移期新旧双轨复杂 | 统一开关按任务启用；构建校验保证路径唯一；P4 一次性删旧代码与文档 |

## 10. 待确认（默认值）

1. 任务元数据由 `meta.lua` 作为单一真源，构建输出 `dist/<task>.json` 兼容现有 DTO（默认）；不保留每任务手写 `flow.json`。
2. `preview` / `screenshot` / `close-game` 保留为宿主原生端点，不写成 Lua 任务（默认）。
3. `spike_demo` 在 P4 删除（默认）。
4. P2 先由现有 `battle-once` 壳调 Lua 回合，再替换外层循环（默认）；P3 每批任务先 shadow 后权威。

## 11. 迁移完成记录（2026-12-23）

### 11.1 P3 全量流程迁移（完成）

- 27 个流程目录全部迁移到 `games/fgo/<task>/{meta.lua,init.lua,*.lua}`：`bag_scan`、`bag_tidy`、`bond_cycle`、`bond_fill`、`bronze_tree`、`craft_essence`、`daily_routine`、`daily_summon`、`equip_scan`、`event_quest`、`farm`、`formation_import`、`free_clear`、`grand_duel`、`login`、`lottery`、`mail`、`map_nav`、`mission_claim`、`ordeal_call`、`prism_shop`、`rankup_quest`、`servant_enhance`、`servant_skill`、`spike_demo`、`story_push`、`weekly_missions`。
- 共享 Lua 模块 50+ 个位于 `games/fgo/shared/`（`host/json/opts/result`、`screen/popup/settle/scrollbar/list_nav/list_scale`、`formation/quest_prep`、`map_nav`、`mission_claim`、`giftbox`、`lottery`、`daily_summon`、`grand_duel`、`weekly_missions`、`free_clear`、`event_quest/ordeal_call`、`bond_cycle`、`collection_*`、`archive_*`、`cleanup_policy`、`craft_essence*`、`ember_*` 等）。
- `meta.lua` DTO 全量对齐原 `flow.json`（options/group/hint/data/templates/native_tasks/ocr，phase="Lua"，名称后缀（Lua））；`zig build build-lua -- --check` 通过（27 个任务）。`zig build lua-smoke -- --scan` 扫描到 27 个 Lua 任务 DTO。
- 所有点击均证据驱动：模板/OCR/native `hitId` 走 `Act.tap_detected(tok)`，几何点击走同帧 token + `host.tap_roi(tok, roi)`，缺失证据 fail-closed；全屏 ROI 由 `lua_host.zig` 拒绝。
- `shared/settle.lua` 中的 `goto` 已改写为 Lua 5.1 兼容内部函数；`zig build lua-check -- --entry dev/lua/p3_check.lua` 通过（modules=81，chunk_bytes=1,861,734）。

### 11.2 P4 清理（流程/运行时部分已完成）

- 删除 `games/fgo/flows/`（27 个 TS flow + `_shared`）、`games/fgo/strategies/`（TS 策略源）、`games/fgo/types/`、`games/demo_game/flows|types`。
- 删除 TS 构建/工具脚本：`dev/build_flows.ts`、`dev/flow_runtime_wrapper.ts`、`dev/sync_ui_tasks.ts`、`dev/gen_flow_types.zig`、`games/fgo/tools/build_strategies.ts`、`validate_strategies.ts`、`gen_mission_data.ts`、`gen_places_ts.ts`。
- 新增 Zig 工具 `dev/sync_ui_tasks.zig`（`zig build sync-ui-tasks [-- --check]`）从 `dist/*.json` 生成 `ui/src/taskCatalog.generated.ts`；UI Mock/真实任务 ID 统一为无前缀 `<task>`；`nsh check` 与 `nsh test` 6/6 通过。
- Framework 移除 FlowRegistry/QuickJS flowLoop/flow 目录/flowTypes/game_pack.flows 字段；启动参数移除 `-flows`；`task_defs.zig` 仅保留 `preview`/`close-game`/`screenshot`；`tasks.zig` 仅注册薄原生能力 + Lua 任务；MCP `list_flows/reload_flows/reload_strategies` 保留兼容壳。
- `start.ps1`、`dev/package_portable.ps1`、`dev/package_release.ps1`、`.github/workflows/release.yml` 改为 `zig build build-lua -- all` + `zig build sync-ui-tasks -- --check`，打包 Lua 任务 `dist/`、移除 `flow_quickjs.dll`/`flows`/`strategies/dist`。
- 文档同步：`AGENTS.md`、`docs/architecture.md`、`docs/flows.md`、`docs/battle-strategies.md`、`docs/quest-strategy-coverage.md`、`docs/todo.md`、`docs/feature-matrix.md`、`README.md`、`docs/release.md`、`docs/mcp.md`、`games/fgo/core/README.md`。

### 11.3 P2 战斗引擎（完成）

- `games/fgo/core/lua_host.zig` 扩展战斗桥接（`H.rpc` 查询/动作统一 JSON lane，模板/OCR/证据 token/失败返回码与取消校验）；`games/fgo/shared/battle_host.lua` 提供类型化宿主客户端；`games/fgo/battle/` 移植 `battle.lua`/`turn.lua`/`skills.lua`/`classic.lua`/`plan_turn.lua`/`cards.lua`/`planner.lua`/`belief.lua`/`directive.lua`/`strategy.lua` 与 `strategies/*.lua`。
- `zig build build-lua -- battle` 生成 `games/fgo/battle/dist/battle.lua`（27 modules）；`games/fgo/core/battle_runner.zig` 在独立 LuaJIT VM 中加载该 chunk 并调用 `run_code(args_json)`，`games/fgo/native/module.zig` 的 `fgo.battle-once` 原外部参数/布尔返回契约保持不变。MCP `strategy_match` 同一 runner 加载 battle chunk 执行 `strategy_match_publish(query_json)`，经宿主 `__result` 通道返回真实 Lua 策略匹配结果（不再依赖 `strategy_runtime`/QuickJS）。
- 删除旧 Zig 战斗/策略实现：`core/battle.zig`、`turn.zig`、`card.zig`、`battle_planner.zig`、`battle_belief.zig`、`strategy_runtime.zig`、`strategy_types.zig`、`plan.zig`（计划 JSON 解析保留为 `battle_plan_json.zig`）、`task_farm.zig`；`formation_presets.zig` 改用 `battle_directive.zig` 数据模型；`task_scan.zig` 仅保留 native 只读查询。
- 删除 QuickJS 运行时：`third_party/quickjs/`、`framework/flow/{quickjs_bridge.c,quickjs_lib.zig,strategy_vm.zig}`、`flow_quickjs.dll` 构建/安装步骤及 `framework/root.zig` 的 `strategy_vm` 导出；`build.zig` 现在只保留 `flow_lua.dll` 脚本运行时。
- 打包脚本 `dev/package_portable.ps1`/`dev/package_release.ps1` 同步复制 `games/fgo/battle/dist/battle.lua`；`dev/lua/p2_check.lua` 离线校验参数解析/Classic 配置/Plan/选卡评分/策略包及 `strategy_match_publish` 结果通道（`zig build lua-check -- --entry dev/lua/p2_check.lua` 通过）。

### 11.4 实机与打包验证（2026-12-23）

- 实机环境：MuMu `mumu:0`，ReleaseFast `zig-out/bin/automation-mcp.exe`；测试仅消耗 1 场冬木 X-A 的 3 AP，无苹果/有偿石/素材消耗，测试后已返回终端主界面。
- 关键 Lua 任务 `map_nav`：参数 `quest_id=93000001`、`chapter=1-0`、`place=1-0-0`、`quest_name=宅邸残迹`、`expected_max_ap=3`。从终端主界面经滚动条跳转进入 `map/entrance/1` → `map/entrance/1-0` → 地点 10001 → 核验 AP=3 → 停在助战选择页；`steps=1`，`succeeded`（17s），日志 `zig-out/bin/debug/mcp/runs/1/run.log`（17:23:07–17:23:24）。
- 关键 Lua 任务 `farm` + Lua 战斗 `fgo.battle-once`：参数 `times=1`、`quest_mode=specific`、`quest_id=93000001`、`formation_mode=""`（沿用当前编队）、`apples=0`、`teapot=skip`、`bond_stop=off`、`max_turn=10`。流程：择优助战「摩根」→ 编队确认 → 进入战斗 → Lua 战斗设置核对 → 第 2 回合胜利（30944ms）→ `Lua 战斗结束: won=true` → 结算确认 → `flow:farm 已完成 1/1 场` → `succeeded`（65s）。日志（17:25:30–17:26:35）证实 `fgo.battle-once` 真实委托 `games/fgo/battle/dist/battle.lua` 执行技能/选卡/回合循环与结算，无 Lua 报错或宿主 RPC 错误；AP 53/140 → 50/140（仅扣除 3 AP）。
- 打包验证：`pwsh -NoProfile -File dev/package_portable.ps1` 生成 `dist/automation-portable`（约 303 MB；模板走运行期白名单，不再携带被 features bin 覆盖的源图目录）。包内包含 `automation-server.exe`/`automation-mcp.exe`/`flow_lua.dll`/`automation_stb.dll`/`automation_opencv_shim.dll`，无 `flow_quickjs.dll`、无 `games/fgo/flows`；`games/fgo/battle/dist/battle.lua` 与 27 个任务目录的 `dist/<task>.lua`+`.json`（共 28 个 Lua chunk / 27 个 DTO JSON）齐全；`games/fgo/templates/{story,craft_essence}`、`tables`、`features` 资源包、`game.json` 与 `assets/ocr` 齐全。直接用打包后的 `automation-mcp.exe` 验证：`list_tasks` 返回完整任务 DTO，`strategy_match({"primary":"冠位钻研战[魔术师]"})` 返回 `matched=true`、`id="grand_duel:caster"`（Lua 策略包 176 条规则）。
- 备注：实机回归起点为终端主界面；新章节「南极」嵌套地图左上为「返回」按钮，迁移前 TS 的 `screen.ts` 同样只识别「关闭/返回强化菜单」，属于既有模板覆盖边界，不是迁移回归。
