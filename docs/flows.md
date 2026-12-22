# Lua 任务与流程（LuaJIT）

> P3 已完成：原 27 个 TS 流程全部迁移为 `games/fgo/<task>/` LuaJIT 任务；QuickJS/TS 流程运行时已退役。

## 概览

- 所有游戏任务以 LuaJIT（Lua 5.1 语法 + `goto` 可用）编写：`games/fgo/<task>/{meta.lua,init.lua,*.lua}`。
- 构建期由 Zig 工具 `games/fgo/tools/build_lua.zig` 做静态 `require` 分层校验并把源码打包成单文件 chunk：`dist/<task>.lua`；`meta.lua` 生成 `dist/<task>.json`（UI/MCP/HTTP DTO）。构建产物**不入库**（`.gitignore`）。
- 运行时由 `flow_lua.dll`（LuaJIT 2.1 + `framework/flow/lua_bridge.c`）在任务线程内执行；FGO 侧桥接在 `games/fgo/core/lua_host.zig`，通用执行循环在 `games/fgo/core/lua_engine.zig`，战斗热循环由 `games/fgo/core/battle_runner.zig` 加载 `battle/dist/battle.lua` 执行（`fgo.battle-once` 外部契约不变）。
- 识别（模板匹配/OCR/特征/卡牌打分/设备控制）全部留在 Zig；Lua 只做流程编排与战斗决策，只能通过 `H` / `Act` / `Svc` 与 `shared.host` 封装的宿主通道操作设备。

## 目录与分层

```text
games/fgo/
  shared/            # 通用编排积木（host/opts/json/screen/popup/settle/scrollbar/formation/quest_prep/...）
  battle/            # Lua 战斗引擎与策略（cards/planner/belief/directive/strategy/strategies/*）
  gen/               # 构建期生成：tables/*.lua 与 api.d.lua（不入库）
  <task>/            # 任务目录（如 farm/login/bag_scan/...）
    meta.lua         # 任务元数据（纯字面量表）
    init.lua         # 任务入口：start(cfg_json) / step() -> 0|1|2|3
    *.lua            # 任务局部模块
    dist/<task>.lua  # 构建产物（不入库）
    dist/<task>.json # 构建产物（不入库）
```

依赖方向（构建器中强制校验）：

```text
<task>  →  battle/  →  shared/  →  gen/ + 全局 H / Act / Svc
```

- `<task>` 可以 require 同任务局部模块、`shared.*`、`battle.*`、`gen.*`，禁止 require 其他任务。
- `shared/` 只能 require `shared.*` / `gen.*`，禁止 require `battle.*` 或任务。
- `battle/` 可 require `battle.*`、`shared.*`、`gen.*`。
- `require` 只接受字符串字面量，禁止动态拼接。

## 构建与校验

```powershell
zig build fgo-lua-gen                          # tables/*.tsv → gen/tables/*.lua + gen/api.d.lua
zig build build-lua -- all                     # 构建全部任务 chunk、DTO 与 battle/dist/battle.lua
zig build build-lua -- battle                  # 只构建 Lua 战斗引擎 chunk
zig build build-lua -- farm --check            # 只校验指定任务（分层 require / meta.lua schema）
zig build sync-ui-tasks                        # 从 dist/*.json 生成 ui/src/taskCatalog.generated.ts
zig build lua-check -- --entry dev/lua/p1_check.lua
zig build lua-check -- --entry dev/lua/p2_check.lua
zig build lua-check -- --entry dev/lua/p3_check.lua
zig build lua-smoke -- --scan                  # 离线扫描已注册任务 DTO
```

- `meta.lua` 只支持字面量 table/string/number/boolean（无表达式/函数），解析器校验字段白名单、选项类型、重复 key、select choices/choice_titles 等长；非法直接构建失败。
- 任务 `id` 即目录名（如 `farm`、`mail`），不再有 `flow:` 前缀。

## 任务协议

`init.lua` 返回表：

```lua
local result = require("shared.result") -- RUNNING=0, DONE=1, FAILED=2, CANCELLED=3
local M = {}
local state = nil

function M.start(cfg_json)
    -- 解析 cfg_json（通常 shared.host 的 json.decode / task 选项解析器）
    state = { ... }
    return true
end

function M.step()
    -- 每次调用推进一个同步步骤；长流程可在单次 step 内完成（由取消令牌中断）
    return result.DONE
end

return M
```

- `lua_engine.runTask` 创建 VM，调用 `start(opts_json)` 后循环 `step()` 直到 DONE/FAILED/CANCELLED；异常/非法返回按 fault/failed 收口并写日志。
- `step()` 边界检查 `dist/<task>.lua` 的 mtime/size 变化并热重载 chunk；语法/加载失败保留旧模块与 `STATE`；成功替换后下一 step 生效（无需重编 exe/重启）。
- 输出选项 DTO 默认值：`meta.lua` 的 `default` 为空字符串时构建器 JSON 会省略该字段（既有行为）。

## 宿主 API（H / Act / Svc 与 shared.host）

`games/fgo/core/lua_host.zig` 生成只读全局表；`gen/api.d.lua` 提供 EmmyLua 类型注释。

- `H.rpc(op, args_json)`：通过 JSON lane 调用宿主查询/动作（`refresh`、`match`、`match_any`、`match_all`、`ocr`、`ocr_lines`、`tap_roi`、`tap_ocr`、`avg_color`、`image_stats`、`count_pixels`、`snapshot`、`diff_ratio`、`swipe`、`drag_hold`、`log`、`tech_log`、`data_read`、`data_write`、`call_native`、`run_native`、`launch_app`、`stop_app`、`now_ms`、`template_available` 等；战斗查询/动作为 `battle_*` 扩展）。
- `Act.tap_detected(tok)`：只接受当前帧识别（模板/OCR/native 查询 `hitId`/战斗查询）注册的 token；同帧校验、一次性消费，换帧/重复使用/伪造 token 返回负错误码（fail-closed）。
- `Svc.cancelled()` / `Svc.sleep(ms)` / `Svc.now_ms()`：取消感知等待与单调时钟。
- `shared.host`：在 `H.rpc` 上封装 `refresh` / `match` / `match_tap` / `match_any` / `match_all` / `ocr_text` / `ocr_int` / `ocr_lines` / `tap_roi(tok, roi)` / `tap_ocr` / 图像统计 / swipe / data / native 调用等常用方法。
- `games/fgo/shared/` 提供统一 opts/json/result/log/screen/popup/settle/scrollbar/list_nav/formation/quest_prep 等共享模块；新增任务优先复用，禁止复制粘贴流程逻辑。

## 安全与识别约束

- 所有模板匹配/OCR 必须显式传入局部 ROI；`lua_host.zig` 拒绝 1280×720 全屏 ROI；禁止定义 `FULL_SCREEN`/`FULL` 等全屏常量。
- 静态 UI 只用带 alpha mask 的模板识别；动态数值/名称/列表文本才用 OCR（任务 `meta.lua` 必须声明 `ocr = true` 且受限）。
- 点击必须同帧证据绑定：模板/OCR/native 命中中心用 `Act.tap_detected(tok)`；需要点击识别矩形内的其他点时必须先取得同帧 `tok` 再 `host.tap_roi(tok, roi)`；无证据 fail-closed，禁止裸坐标点击。
- 扫描/盘点/整理等安全敏感任务必须保留白名单、dry-run、二次确认与账本校验。

## 模板阈值 meta 与重载

- 模板可在 PNG 同查找目录放置 `<name>.meta.json`：`{ "threshold": 0.05, "description": "..." }`（SQDIFF_NORMED，越低越像；`score <= threshold` 命中）。
- Lua 匹配阈值优先级：显式 `th` 参数 > 模板 meta > fail-closed。
- `reload_templates` / `POST /api/admin/reload` 运行中只挂起，任务结束后在任务边界生效；模板缓存与 meta 缓存一起清理。
- 修改 Lua 源码后运行 `zig build build-lua -- <task>`，下一 step 自动加载新 chunk（不需要 `reload_flows`）。

## Native 任务与查询（混合模式）

- 通用注册表：`framework/flow/native_registry.zig`（id/title/description/run/query）。
- `games/fgo/native/module.zig` 注册只读查询与少数原生能力：`fgo.launch-app`、`fgo.battle-once`、`fgo.servant-locate/verify/info`、`fgo.atlas-locate`、`fgo.nav-query`、`fgo.collection-page-scan`、`fgo.stock-sidebar-read`、`fgo.bright-count`、`fgo.equip-locate`、`fgo.formation-read-slots`、`fgo.support-locate`、`fgo.formation-cache`、`fgo.mystic-code-ensure` 等。
- 任务 `meta.lua` 的 `templates` / `data` / `native_tasks` / `ocr` 白名单由 Lua host 强制校验；未声明/不存在的模板、文件、native id 或 OCR 均 fail-closed。
- native 只读查询返回的 `hitId` 已在 `lua_host.zig` 注册为同帧证据 token，可直接 `Act.tap_detected(resp.hitId)`。
- MCP `list_flows` / `reload_flows` 仅为兼容保留（返回空/成功）；任务列表统一通过 `list_tasks` / `GET /api/tasks` / UI WS 获取，包含 3 个原生薄能力（`preview`、`close-game`、`screenshot`）与全部 Lua 任务。

## UI 任务目录与第二游戏包

- `ui/src/taskCatalog.generated.ts` 由 `dev/sync_ui_tasks.zig` 读取 `games/fgo/*/dist/<task>.json` 生成（`zig build sync-ui-tasks`；`-- --check` 校验是否最新）。Mock 模式与真实模式均使用无前缀任务 id。
- `games/demo_game/` 为最小第二游戏包示例（`game.json` + 模板目录）；host 支持 `-game <dir>` 统一解析 `game.json`（`templates`/`ocr`/`tables`/`region`/`preloadTemplates`/`legacyDataDirs`），Lua 任务从 `<game_dir>/<task>/dist/` 扫描。
