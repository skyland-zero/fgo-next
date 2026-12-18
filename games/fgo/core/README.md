# games/fgo/core 模块对照

FGO 游戏逻辑层：**语义与常量来源以 FGO-py / MaaFgo / MaaFramework 为准**（2026-12-13 来源纠正）。
通用运行时（Context/Device/Vision/OCR/Flow）在 `framework/`，由 `fgo_next` 模块导出；本目录经 `@import("fgo_next")` 使用。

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
| 刷本主循环 | task_farm.zig（✅ 已实现）+ plan.zig（✅ BBC 操作序列） | 3 |
| 日常与礼物盒 | task_daily.zig（✅ 已实现）/ task_mail.zig（✅ 已实现；MaaFgo 筛选/领取 + FGO-py 逐行徽标） | 4 |
| 地图导航 | navigate.zig + nav_route.zig + nav_atlas.zig + places.zig（✅ 数据驱动选关） | 4 |
| 助战筛选 | support.zig（✅ 已实现） | 4 |
| 生成表 | `../tables/*.tsv` + tables.zig 解析 | 3 |
| 扩展任务（强化/技能/幕间/free 本/推主线等） | task_lottery.zig（✅ 已实现；MaaFgo 无限池 + FGO-py 停机语义）/ task_scan.zig（✅ 已实现；从者 + 礼装 8 列小图标/特征矩阵）/ task_enhance.zig（✅ 已实现；强化三任务）/ task_bond_fill.zig（✅ 已实现；当前编队最小闭环）/ task_story.zig / task_misc.zig（✅ 骨架） | 4 |
| 任务注册表 | 游戏包 `games/fgo/native/tasks.zig` + `task_defs.zig`（✅ 已接真，preview 由通用 Engine 内置） | 2-4 |

功能对照全表（MaaFgo 35 任务 / BBChannel → 落点）见 `../../../docs/feature-matrix.md`。

原则：模块语义一一对应，阈值常量逐字平移（来源以 FGO-py/MaaFgo 优先），
每移植一个文件就跑对应测试译本（见 PLAN.md 阶段 3-4 闸口）。
