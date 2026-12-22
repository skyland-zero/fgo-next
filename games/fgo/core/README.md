# games/fgo/core 模块说明

FGO 游戏逻辑核心（Zig）：**通用流程/战斗编排已迁移 LuaJIT**（`games/fgo/shared/`、`games/fgo/battle/`、`games/fgo/<task>/`）；本目录只保留识别、数据表、设备适配、native 只读查询与 Lua 宿主桥接。

- 新建自动化任务请写 Lua：`games/fgo/<task>/{meta.lua,init.lua}`，复用 `shared/` 通用积木与 `battle/` 战斗/策略模块，使用 `zig build build-lua -- <task> --check` 校验；战斗引擎/策略在 `games/fgo/battle/`，构建产物 `battle/dist/battle.lua`，由 `battle_runner.zig` 驱动 `fgo.battle-once` 与 MCP `strategy_match`。
- 识别/查询热点（模板匹配、OCR、特征扫描、`fgo.servant-locate`、`fgo.collection-page-scan` 等）继续留在 Zig native 查询，通过 `H`/`Act`/`Svc` 暴露给 Lua。

| 模块 | 职责 |
|---|---|
| `lua_host.zig` / `lua_engine.zig` / `battle_runner.zig` | FGO Lua 宿主 RPC（H/Act/Svc、证据 token、模板/OCR/data/native 白名单、战斗桥接）、任务执行/热重载循环与 `fgo.battle-once` 的 Lua 战斗运行器 |
| `detect.zig` / `detect_interlude.zig` / `support.zig` / `servant_*.zig` | 画面识别、战斗状态读取、助战与从者特征识别 |
| `tables.zig` / `battlemeta.zig` / `formations.zig` / `formation_ui.zig` / `nav_world.zig` / `nav_atlas.zig` | 表数据、编队/图鉴、导航与查询 |
| `task_enhance.zig` / `task_scan.zig` | native 只读查询实现（从者定位/核验/信息、背包页面扫描、所持栏位读取） |
| `task_misc.zig` | 原生截图任务 |
| `team.zig` / `mystic_code.zig` / `keys.zig` / `scrollbar.zig` / `list_scale.zig` | 编队画像、御主礼装、键位矩形、滚动条/缩放几何 |
| `battle_directive.zig` / `battle_plan_json.zig` / `presets.zig` | 编队预设/计划 JSON 解析与宿主桥接返回的指令数据模型（执行逻辑在 Lua `battle/`） |

完整任务/宿主 API 文档见 [docs/flows.md](../../../docs/flows.md)、[docs/lua-migration-plan.md](../../../docs/lua-migration-plan.md)。
