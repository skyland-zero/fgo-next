# src/core 移植对照

与旧 Go 工程 `internal/core/` 同名文件逐个移植：

| 旧文件 | 新文件 | 阶段 |
|---|---|---|
| context.go | context.zig（✅ 取消令牌骨架） | 3 |
| card.go | card.zig（✅ 占位） | 3 |
| detect*.go | detect.zig（✅ 占位）+ detect_skill/servant/material/map/home/daily.zig | 3 |
| turn.go / smartturn.go | turn.zig / smart_turn.zig | 3 |
| battle.go | battle.zig | 3 |
| tasks.go（farm 部分） | task_farm.zig（✅ 骨架）+ plan.zig（✅ BBC 操作序列骨架） | 3 |
| tasks_daily.go / mail.go | task_daily.zig（✅ 骨架）/ task_mail.zig（✅ 骨架） | 4 |
| navigate.go | navigate.zig（✅ 骨架） | 4 |
| support.go / support_select.go | support.zig（✅ 骨架） | 4 |
| keys.go | keys.zig | 3 |
| places_gen.go 等生成表 | `../../tables/*.tsv` + tables.zig 解析 | 3 |
| MaaFgo 新增任务（强化/技能/幕间/free本/推主线等） | task_enhance.zig / task_story.zig / task_lottery.zig / task_scan.zig / task_login.zig / task_misc.zig（✅ 骨架） | 4 |
| 任务注册表（全部任务定义集中处） | tasks.zig（✅ 已接真，preview 已实现、其余桩） | 2-4 |

功能对照全表（MaaFgo 35 任务 / BBChannel / 旧 Go 九任务 → 落点）见 `../../docs/feature-matrix.md`。

原则：文件名与函数语义一一对应，阈值常量逐字平移，
每移植一个文件就跑对应的旧测试译本（见 PLAN.md 阶段 3-4 闸口）。
