# src/core 移植对照

落点索引与旧 Go 工程 `internal/core/` 同名对应；但**语义与常量来源以
FGO-py / MaaFgo / MaaFramework 为准**（2026-12-13 来源纠正）：旧 Go 是照
Maa 系做的轻量版，仅引擎模块以其为对照，core 其余部分不要照搬 Go。

| 旧文件 | 新文件 | 阶段 |
|---|---|---|
| context.go | context.zig（✅ 完整 Context：Refresh/Match/OCR/WaitUntil 等，2026-12-13） | 3 |
| keys.go | keys.zig（✅ 识别矩形表：点击一律走识别矩形/命中中心，2026-12-13） | 3 |
| plan（BBC/Chaldea 序列） | plan.zig（✅ JSON 解析）+ turn.zig PlanTurn（✅ 执行：技能/宝具/选卡） | 3 |
| 预设/预设库 | presets.zig + `../../tables/presets.json`（✅ 机制模板库，2026-12-13） | 3 |
| templates.go + vision.LoadTemplate | `../templates.zig`（✅ load/loadImage/names，区服覆盖+alpha mask）+ `../vision.zig` fit/resize | 3 |
| card.go | card.zig（✅ FGO-py ClassicTurn.selectCard 打分移植，2026-12-13；Turn.evaluate 与 MaaFgo 补牌分层待 turn 切片） | 3 |
| detect*.go | detect.zig（✅ 占位）+ detect_skill/servant/material/map/home/daily.zig | 3 |
| turn.go / smartturn.go | turn.zig（✅ ClassicTurn+Turn+PlanTurn，2026-12-13；smart 融合在 Turn）/ smart_turn.zig（未单列） | 3 |
| battle.go | battle.zig（✅ 单场状态环，2026-12-13） | 3 |
| tasks.go（farm 部分） | task_farm.zig（✅ 骨架）+ plan.zig（✅ BBC 操作序列骨架） | 3 |
| tasks_daily.go / mail.go | task_daily.zig（✅ 已实现）/ task_mail.zig（✅ 已实现；MaaFgo 筛选/领取 + FGO-py 逐行徽标） | 4 |
| navigate.go | navigate.zig + nav_route.zig + nav_atlas.zig + places.zig（✅ 数据驱动选关） | 4 |
| support.go / support_select.go | support.zig（✅ 骨架） | 4 |
| keys.go | keys.zig | 3 |
| places_gen.go 等生成表 | `../../tables/*.tsv` + tables.zig 解析 | 3 |
| MaaFgo 新增任务（强化/技能/幕间/free本/推主线等） | task_lottery.zig（✅ 已实现；MaaFgo 无限池 + FGO-py 停机语义）/ task_scan.zig（✅ 已实现；从者 + 礼装 8 列小图标/特征矩阵）/ task_enhance.zig（✅ 已实现；强化三任务）/ task_bond_fill.zig（✅ 已实现；当前编队最小闭环）/ task_story.zig / task_misc.zig（✅ 骨架） | 4 |
| 任务注册表（全部任务定义集中处） | tasks.zig（✅ 已接真，preview 已实现、其余桩） | 2-4 |

功能对照全表（MaaFgo 35 任务 / BBChannel / 旧 Go 九任务 → 落点）见 `../../docs/feature-matrix.md`。

原则：文件名与函数语义一一对应，阈值常量逐字平移（来源：FGO-py/MaaFgo 优先，
旧 Go 仅作引擎束与历史数值旁证），每移植一个文件就跑对应测试译本（见 PLAN.md 阶段 3-4 闸口）。
