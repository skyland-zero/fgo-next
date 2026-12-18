# 架构：Automation Core + Game Pack + Mixed 任务

## 分层

```text
Host (fgo-server / fgo-mcp)
  └─ Automation Core（framework/，游戏无关）
       Device / Vision / Context / Engine / FlowRuntime / NativeRegistry / Notify / Protocol
  └─ Game Pack（games/<id>/，游戏相关）
       game.json / templates / tables / cards / assets / core Zig 模块 / native 模块 / flows TS / types
```

- Core 不 import games/；Game Pack 依赖 Core 注册表。构建上 Core 是 `fgo_next` 模块，FGO 游戏包是独立的 `fgo_game` 模块（只依赖 `fgo_next`，匿名表导入与 FGO core 模块都挂在游戏模块上）。
- 任务三种写法对应 NSH mixed 模式：
  - 纯 TS：flow.ts → flow.js → 进程内 QuickJS；改流程不用编 Zig。
  - 纯 Zig：游戏 native 任务/操作；高频/性能敏感逻辑。
  - 混合：TSX 流程经 `ctx.runNative` 调 native 任务；原生战斗循环在回合边界反向调用 TSX `onTurn` Hook。
- 参考 MAA 的 Core / Custom-Agent 分离与受控 Context 思路，但不采用 Pipeline JSON；参考 NSH 的“原生模块 + QuickJS + 类型契约 + capability 白名单 + TSX 热更新”思路，但不引入 Rust UI 宿主。

## 当前实现（2026-12-18）

- 通用基础设施按领域分组：`framework/protocol/`（api/http_server/http_extension/sse/ui_ws/mcp/mcp_extension）、`framework/engine/`（engine.zig、context.zig、task_registry.zig、game_pack.zig）、`framework/device/`、`framework/vision/`、`framework/notify/`、`framework/flow/`。
- `framework/root.zig` 只导出通用模块（含 `http_extension`/`mcp_extension`）；`framework/main.zig` / `framework/mcp_main.zig` 为两个入口，导入 `fgo_game` 注册游戏任务并注入协议扩展。
- **协议扩展接口**：
  - `framework/protocol/http_extension.zig`：`Route`/`RouteContext`/`Request`/`ResponseWriter`/`Extension`；通用 `http_server` 负责鉴权/CORS/核心路由，未知方法返回 405，游戏包路由经 `Config.extensions` 分派。
  - `framework/protocol/mcp_extension.zig`：`ToolDef`/`ToolContext`/`Tool`/`Extension` 与共享参数/结果小工具；通用 `mcp.zig` 的 `tools/list`/`tools/call` 会合并并分派扩展工具，`run(..., extensions)` 注入。
- **FGO 游戏包**：
  - `games/fgo/core/`：全部 FGO 战场/任务/表/编队/导航逻辑（Phase 3b-2b 迁入，经 `fgo_next` 使用通用 Context/Vision/Device/Protocol）；`games/fgo/core/root.zig` 为模块索引，`battle_tests.zig` 保留为测试根。
  - `games/fgo/native/`：`module.zig` 注册 `fgo.login`、`fgo.daily-fp`、`fgo.battle-once` 与任务注册；`tasks.zig` 注册全部 FGO 任务 runner 与原始 opts JSON → `FarmOptions` 解析；`task_defs.zig` 保存 FGO 任务元数据；`http_routes.zig` 提供编队/图鉴 API 路由；`mcp_tools.zig` 提供编队/攻略/识别探针工具。
  - `games/fgo/root.zig`：统一导出 `core`、`native`、`register`、`getTaskMeta`、`http_extension`、`mcp_extension`。
- `framework/flow/`：vm、quickjs_lib（`flow_quickjs.dll` 动态加载）、bindings、quickjs_bridge.c、manifest、registry、native_registry、runner；原生循环可经 `Context.invokeFlowHook` 反向调用 TSX hooks（如战斗 `onTurn`）。
- `framework/engine/`：`engine.zig` 不 import 任何游戏逻辑；`Context` 提供通用 Context/CancelToken/TeamProfile；`task_registry` 保存游戏注册的任务元数据与 runner 回调，`startTaskJson(task_id, interval, opts_json)` 统一接收原始 JSON 选项；`reloadStrategies` 走游戏注册回调；`flow_dir` 由入口/游戏包经 `setFlowDir` 注入，不再内置游戏默认路径。
- `games/fgo/templates/`（16661 个模板文件）、`games/fgo/cards/`（476 张立绘卡图）、`games/fgo/tables/`（生成表/攻略 JSON）、`games/fgo/assets/`（资源抓取产物）、`games/fgo/flows/`、`games/fgo/types/` 均由游戏包自包含；`games/fgo/game.json` 使用相对路径 `templates` / `tables` / `flows` / `types`，OCR 共享 `assets/ocr`。
- QuickJS 以独立 DLL 交付（约 1.16 MB）：主 exe 不引 libc，保留 Debug 自研后端约 4s 增量编译；DLL 缺失时 flow fail-closed。
- `TemplateStore` 支持 `<name>.meta.json` 阈值；flow 匹配不隐式回退 0.05，必须显式参数或 meta。模板 reload 在任务运行中排队到任务边界。
- MCP 支持 `list_flows` / `reload_flows` 与 `start_task` 的 `flow:<id>`。

## 目标目录

- `framework/{engine,device,vision,flow,protocol,notify}/`
- `games/fgo/{game.json,root.zig,templates,tables,cards,assets,core,native,flows,types}/`
- `third_party/quickjs/`

当前 `games/fgo/` 已自包含模板/表/流程/核心逻辑/native 注册/HTTP 与 MCP 扩展；`framework/` 只保留游戏无关的基础设施与协议层；游戏专属代码与资源位于 `games/`，顶层 `assets/` 仅保留共享 OCR 运行时（`assets/ocr/`）。

## 迁移阶段状态

- Phase 0 QuickJS 嵌入 spike：完成（含取消、超时、内存限制、无效 token 拒绝、DLL 动态加载）。
- Phase 1 FlowRuntime/manifest/capability/模板 meta/热重载：完成；`zig build flow-types` 从 Zig 契约 + NativeRegistry 元数据生成 `games/fgo/types/fgo.d.ts`。
- Phase 2 混合模式：TSX→Zig native 任务白名单调用、`ctx.checkpoint(state)` → 新版本 `resume(ctx,state)` 迁移、原生循环反向 TSX `onTurn` Hook 完成；当前有登录/每日免费友情池/单场战斗三个适配器。
- Phase 4 第二游戏包 `games/demo_game/`：TSX-only 验证通过（独立模板/流程目录，不改 Zig）；host 已支持 `-game <dir>` 从 game.json 解析 templates/flows/ocr，`games/fgo/game.json` 也已接入。
- Phase 3a 资源物理迁移：模板与表资源迁入 `games/fgo/templates`、`games/fgo/tables/` 完成；build.zig 匿名表导入、默认模板/攻略路径、dev 脚本、UI spawn 路径与文档均已更新。
- Phase 3b-1 framework/ 领域分组（旧 `src/`）：`protocol/engine/device/vision/notify` 目录迁移完成，`tables.zig`/`formations.zig`/`battle_tests.zig` 移入 FGO core 层（后于 3b-2b 随其余 core 迁入 `games/fgo/core/`），import 路径批量重写并通过构建/运行回归。
- Phase 3b-2a 引擎任务解耦：`engine.zig` 已通过 `task_registry` 去除对 FGO core 的直接 import；FGO 任务 runner/选项解析/任务元数据迁至 `games/fgo/native/{tasks,task_defs}.zig`；HTTP/MCP/UI WS 统一传原始任务 opts JSON；`Context` 迁至 `framework/engine/context.zig`。
- Phase 3b-2b Core 抽离完成（2026-12-18）：新增 `http_extension`/`mcp_extension` 通用协议扩展接口，FGO 编队/图鉴路由迁至 `games/fgo/native/http_routes.zig`、FGO MCP 工具与探针迁至 `games/fgo/native/mcp_tools.zig`；原 FGO core 目录全部 43 个文件迁入 `games/fgo/core/`（`context.zig` 已先在 engine 层），`framework/root.zig` 移除 FGO/core re-export；新增 `games/fgo/root.zig` 作为 `fgo_game` 模块根，build.zig 将匿名表导入/关联模块/测试根迁到游戏模块；`engine.flow_dir` 去除 FGO 默认值改由入口注入。验证：临时 prefix 构建 `fgo-mcp`/`fgo-server` 通过、`zig build flow-types` 通过，临时 MCP/HTTP 回归通过（通用任务/screenshot/spike flow、FGO 9 个扩展工具与编队/图鉴路由、错误方法 405/404 语义）；未跑单元测试。
- 目录重命名（2026-12-18）：通用 Core 目录 `src/` 重命名为 `framework/`，`build.zig`、文档、源码注释与 UI 注释中的路径同步更新；模块名 `fgo_next` / `fgo_game` 保持不变。验证：`zig build --prefix <temp>` 与 `zig build flow-types` 通过；未跑单元测试。
- FGO 资源收敛（2026-12-18）：原 `assets/cards/`（476 张立绘卡图）迁入 `games/fgo/cards/`（与 `templates/` 同级，`servantCardBytes` 保持 `templates/../cards` 路径）；`assets/atlas_fallback.tsv`、`assets/portraits-missing.txt` 及 gitignore 的 `cards-src/`、`portraits-src/`、`cards-missing.txt`、`atlas_cn_manifest.tsv` 迁入 `games/fgo/assets/`；`assets/` 仅保留共享 `ocr/`。同步下载/转换脚本、`dev/fgo_assets.zig` 与 `.gitignore`。
