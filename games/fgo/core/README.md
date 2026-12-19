# games/fgo/core 模块对照

FGO 游戏逻辑层：**语义与常量来源以 FGO-py / MaaFgo / MaaFramework 为准**（2026-12-13 来源纠正）。
通用运行时（Context/Device/Vision/OCR/Flow）在 `framework/`，由 `fgo_next` 模块导出；本目录经 `@import("fgo_next")` 使用。
新建自动化任务默认优先写 TS 流程：先查 [`../flows/_shared/README.md`](../flows/_shared/README.md) 复用通用 TS 积木与 Zig Native 热点（如 `fgo.quest-battle`、`fgo.servant-locate`），仅高频/密集计算才留在 Zig。

| 模块 | 本项目文件 | 阶段 |
|---|---|---|
| 上下文与识别 | 通用 `framework/engine/context.zig`（✅ 完整 Context：Refresh/Match/OCR/WaitUntil 等，2026-12-13） | 3 |
| 键位与矩形表 | keys.zig（✅ 识别矩形表：点击一律走识别矩形/命中中心，2026-12-13） | 3 |
| 打法序列 | plan.zig（✅ JSON 解析）+ turn.zig PlanTurn（✅ 执行：技能/宝具/选卡） | 3 |
| 预设库 | presets.zig + `../tables/presets.json`（✅ 机制模板库，2026-12-13） | 3 |
| 模板与图像 | 通用 `framework/vision/templates.zig`（✅ load/loadImage/names，区服覆盖+alpha mask）+ `framework/vision/vision.zig` fit/resize | 3 |
| 选卡打分 | card.zig（✅ FGO-py ClassicTurn.selectCard 打分移植，2026-12-13；Turn.evaluate 与 MaaFgo 补牌分层待 turn 切片） | 3 |
| 感知 | detect.zig（✅ 全量感知）+ detect_skill/servant/material/map/home/daily.zig | 3 |
| 回合策略 | turn.zig（✅ ClassicTurn+Turn+PlanTurn，2026-12-13；smart 融合在 Turn）/ smart_turn.zig（未单列） | 3 |
| 战斗状态环 | battle.zig（✅ 单场状态环，2026-12-13） | 3 |
| 刷本主循环 | task_farm.zig（🧪 主链路已接真，战斗核心经幕间/强化任务大量验证）+ plan.zig（✅ 操作序列） | 3 |
| 幕间与强化任务 | task_interlude.zig + detect_interlude.zig（✅ 已实机测试）/ TS 流程 `../flows/rankup_quest/` + native `fgo.quest-battle`（✅ 已实机测试；已统一复用 FGO 滚动条辅助） | 4 |
| 列表辅助（FGO 专属） | list_scale.zig（密排切换）/ scrollbar.zig（右侧金白滚动条上下尖端拖动回顶/到底，TS 侧对应 `../flows/_shared/scrollbar.ts`；禁止放入 `framework/`） | 4 |
| 日常与礼物盒 | task_daily.zig（🧪 login/daily-fp/daily-permanent 已跑通；`talisman` ⚪ 骨架）/ task_mail.zig（🛠 已实现待校准） | 4 |
| 编队与策略 | formation_ui.zig + formations.zig（🧪 幕间智能编队写入已验证）/ strategy_runtime.zig + strategy_types.zig（TS 策略热更新） | 4 |
| 地图导航 | navigate.zig + nav_route.zig + nav_atlas.zig + places.zig（🛠 数据驱动已接，待真机校准） | 4 |
| 助战筛选 | support.zig（✅ 已实现，含编队感知与职阶页签） | 4 |
| 生成表 | `../tables/*.tsv` + tables.zig / battlemeta.zig 解析 | 3 |
| 扩展任务（抽池/扫库/强化/补礼装/主线/杂项） | task_lottery.zig / task_infinity_pool.zig（🛠 待校准）/ task_scan.zig（🧪 `inventory-scan` 与 `roster-scan` 已跑通）/ task_enhance.zig（🧪 `skill-up` 部分验证，`enhance`/`append-skill` 待校准）/ task_bond_fill.zig（🛠 最小闭环待校准）/ task_story.zig（🚧 第一步接真）/ task_misc.zig（🛠 截图已实现） | 4 |
| 任务注册表 | 游戏包 `games/fgo/native/tasks.zig` + `task_defs.zig`（24 条已注册；preview 由通用 Engine 内置） | 2-4 |

功能对照全表与最新测试/TODO 见 `../../../docs/feature-matrix.md` 与 `../../../docs/todo.md`。

原则：模块语义一一对应，阈值常量逐字平移（来源以 FGO-py/MaaFgo 优先），
每移植一个文件就跑对应测试译本（见 PLAN.md 阶段 3-4 闸口）。
